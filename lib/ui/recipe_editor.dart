import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/models.dart';
import '../core/recipe.dart';
import 'fmt.dart' as fmt;
import 'languages.dart';
import 'words.dart';

/// A small heading above a control, inside a card.
class Labelled extends StatelessWidget {
  const Labelled(this.label, {super.key, this.note, required this.child});
  final String label;
  final String? note;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final c = context.yf;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      spacing: YfSpace.s,
      children: [
        Text(label, style: YfType.strong.copyWith(color: c.ink)),
        child,
        if (note != null)
          Text(note!, style: YfType.caption.copyWith(color: c.inkSoft)),
      ],
    );
  }
}

/// MP3, FLAC and so on, with the bitrate where it means something.
class SoundChooser extends StatelessWidget {
  const SoundChooser({
    super.key,
    required this.recipe,
    required this.onChanged,
    this.inCard = true,
  });
  final Recipe recipe;
  final ValueChanged<Recipe> onChanged;
  final bool inCard;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    mainAxisSize: MainAxisSize.min,
    spacing: YfSpace.m,
    children: [
      Labelled(
        'Format',
        note: switch (recipe.sound) {
          SoundFormat.original => 'As the site has it, with nothing lost.',
          SoundFormat.mp3 => 'Plays on everything.',
          SoundFormat.m4a => 'Good sound in small files.',
          SoundFormat.opus => 'The best sound for its size.',
          SoundFormat.flac || SoundFormat.wav =>
            'Big files. It can\'t sound better than the original did.',
        },
        child: YfChips<SoundFormat>(
          inCard: inCard,
          choices: [for (final f in SoundFormat.values) YfChoice(f, f.label)],
          value: recipe.sound,
          onChanged: (f) => onChanged(recipe.copyWith(sound: f)),
        ),
      ),
      if (recipe.sound.lossy)
        Labelled(
          'Bitrate',
          child: YfChips<int>(
            inCard: inCard,
            choices: const [
              YfChoice(128, '128 kbps'),
              YfChoice(192, '192 kbps'),
              YfChoice(256, '256 kbps'),
              YfChoice(320, '320 kbps'),
            ],
            value: recipe.kbps,
            onChanged: (k) => onChanged(recipe.copyWith(kbps: k)),
          ),
        ),
    ],
  );
}

/// Everything about the finished file besides its quality.
class RecipeEditor extends StatelessWidget {
  const RecipeEditor({
    super.key,
    required this.recipe,
    required this.kind,
    required this.onChanged,
    this.link,
    this.local = false,
    this.defaults = false,
  });
  final Recipe recipe;
  final ChoiceKind kind;
  final ValueChanged<Recipe> onChanged;

  /// What is being downloaded, when that is known.
  final LinkResult? link;

  /// For files on this device: nothing to fetch, so no subtitles or cover.
  final bool local;

  /// The settings for all downloads: no trimming.
  final bool defaults;

  @override
  Widget build(BuildContext context) {
    final r = recipe;
    final video = kind != ChoiceKind.audio;
    final chapters = link?.chapters ?? const [];
    final subs = link?.subtitles ?? const [];
    final youtube = link == null || link!.site == 'YouTube';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      spacing: YfSpace.l,
      children: [
        if (video)
          Labelled(
            'File type',
            note: switch (r.box) {
              VideoBox.mp4 => 'Plays on every phone, TV and computer.',
              VideoBox.mkv =>
                'Keeps picture, sound and subtitles exactly as they came.',
              VideoBox.webm =>
                'For the web. Picks VP9 or AV1; other video becomes an MKV.',
              VideoBox.gif => 'A short clip without sound. Best for a few seconds: longer ones get very big.',
            },
            child: YfSegmented<VideoBox>(
              // Made from files already here: nobody wants an hour as a GIF.
              values: [
                for (final b in VideoBox.values)
                  if (local || b != VideoBox.gif) b,
              ],
              labels: ['MP4', 'MKV', 'WebM', if (local) 'GIF'],
              value: r.box,
              onChanged: (b) => onChanged(r.copyWith(box: b)),
            ),
          ),
        if (!defaults)
          TrimEditor(recipe: r, duration: link?.duration, onChanged: onChanged),
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: YfSpace.s,
          children: [
            if (!local && (defaults || subs.isNotEmpty)) ...[
              YfRow(
                icon: Ph.subtitles,
                title: 'Subtitles',
                detail: r.subtitles.isEmpty
                    ? 'None'
                    : r.subtitles.map((s) => _nameOf(s, subs)).join(', '),
                onTap: () async {
                  final picked = await showYfSheet<List<String>>(
                    context,
                    scrolls: false,
                    builder: (_) =>
                        _LanguagePicker(all: subs, chosen: r.subtitles),
                  );
                  if (picked != null) onChanged(r.copyWith(subtitles: picked));
                },
              ),
              if (video && r.subtitles.isNotEmpty)
                YfSwitchRow(
                  icon: Ph.filmStrip,
                  title: 'Inside the video',
                  detail: 'Off saves them as a file next to it',
                  value: r.embedSubtitles,
                  onChanged: (v) => onChanged(r.copyWith(embedSubtitles: v)),
                ),
            ],
            if (chapters.length > 1 && !defaults)
              YfSwitchRow(
                icon: Ph.listNumbers,
                title: 'One file per chapter',
                detail: count(chapters.length, 'chapter'),
                value: r.split,
                onChanged: (v) => onChanged(r.copyWith(split: v)),
              ),
            if (kind != ChoiceKind.videoOnly && r.box != VideoBox.gif || !video)
              YfSwitchRow(
                icon: Ph.speakerHigh,
                title: 'Even volume',
                detail: 'Quiet and loud ones play equally loud. Takes longer',
                value: r.even,
                onChanged: (v) => onChanged(r.copyWith(even: v)),
              ),
            if (youtube && !local)
              YfSwitchRow(
                icon: Ph.megaphone,
                title: 'Leave out sponsors',
                detail: defaults
                    ? 'On YouTube, as marked by other viewers'
                    : 'As marked by other viewers',
                value: r.skipSponsors,
                onChanged: (v) => onChanged(r.copyWith(skipSponsors: v)),
              ),
            if (!local) ...[
              YfSwitchRow(
                icon: Ph.image,
                title: 'Cover picture',
                value: r.cover,
                onChanged: (v) => onChanged(r.copyWith(cover: v)),
              ),
              YfSwitchRow(
                icon: Ph.tag,
                title: 'Title, artist and date',
                detail: 'Written into the file for your player',
                value: r.tags,
                onChanged: (v) => onChanged(r.copyWith(tags: v)),
              ),
            ],
          ],
        ),
      ],
    );
  }

  static String _nameOf(String code, List<Subtitle> all) {
    final auto = code.startsWith('~');
    final c = auto ? code.substring(1) : code;
    final s = all.where((s) => s.lang == c && s.auto == auto).firstOrNull;
    return s == null
        ? languageName(code)
        : '${s.name}${auto ? ' (automatic)' : ''}';
  }
}

/// From and to, as times to type or a slider when the length is known.
class TrimEditor extends StatefulWidget {
  const TrimEditor({
    super.key,
    required this.recipe,
    required this.duration,
    required this.onChanged,
  });
  final Recipe recipe;
  final double? duration;
  final ValueChanged<Recipe> onChanged;

  @override
  State<TrimEditor> createState() => _TrimEditorState();
}

/// Seconds from "90", "1:30" or "1:02:03.5"; null when it is no time.
double? parseTime(String s) {
  final parts = s.trim().split(':');
  if (s.trim().isEmpty || parts.length > 3) return null;
  var t = 0.0;
  for (final x in parts) {
    final n = double.tryParse(x);
    if (n == null || !n.isFinite || n < 0) return null;
    t = t * 60 + n;
  }
  return t;
}

class _TrimEditorState extends State<TrimEditor> {
  late final _from = TextEditingController(text: _show(widget.recipe.start));
  late final _to = TextEditingController(text: _show(widget.recipe.end));

  static String _show(double? t) =>
      t == null ? '' : (t < 1 ? '0:00' : fmt.duration(t));

  @override
  void dispose() {
    _from.dispose();
    _to.dispose();
    super.dispose();
  }

  void _typed() {
    final from = parseTime(_from.text), to = parseTime(_to.text);
    if (from != null && to != null && to <= from) return;
    widget.onChanged(
      widget.recipe.copyWith(
        start: () => from == 0 ? null : from,
        end: () => to,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final d = widget.duration;
    final r = widget.recipe;
    return Labelled(
      'Only a part of it',
      note:
          'Cuts land on the nearest full picture, so a second early is normal.',
      child: Column(
        children: [
          Row(
            spacing: YfSpace.s,
            children: [
              Expanded(
                child: YfField(
                  controller: _from,
                  hint: 'From 0:00',
                  keyboard: TextInputType.datetime,
                  onChanged: (_) => _typed(),
                ),
              ),
              Expanded(
                child: YfField(
                  controller: _to,
                  hint: d == null ? 'To the end' : 'To ${fmt.duration(d)}',
                  keyboard: TextInputType.datetime,
                  onChanged: (_) => _typed(),
                ),
              ),
            ],
          ),
          if (d != null && d > 1)
            RangeSlider(
              values: RangeValues(
                (r.start ?? 0).clamp(0, d),
                (r.end ?? d).clamp((r.start ?? 0).clamp(0, d), d),
              ),
              max: d,
              onChanged: (v) {
                if (v.end - v.start < 1) return;
                final from = v.start < 1 ? null : v.start.roundToDouble();
                final to = d - v.end < 1 ? null : v.end.roundToDouble();
                _from.text = _show(from);
                _to.text = _show(to);
                widget.onChanged(r.copyWith(start: () => from, end: () => to));
              },
            ),
        ],
      ),
    );
  }
}

class _LanguagePicker extends StatefulWidget {
  const _LanguagePicker({required this.all, required this.chosen});

  /// What the link offers; empty for the settings.
  final List<Subtitle> all;
  final List<String> chosen;

  @override
  State<_LanguagePicker> createState() => _LanguagePickerState();
}

class _LanguagePickerState extends State<_LanguagePicker> {
  late final _chosen = widget.chosen.toList();
  String _find = '';

  @override
  Widget build(BuildContext context) {
    final c = context.yf;
    final all = widget.all.isEmpty
        ? [
            for (final e in languages.entries) ...[
              (e.key, e.value),
              ('~${e.key}', '${e.value}, also automatic'),
            ],
          ]
        : [
            for (final s in widget.all.where((s) => !s.auto)) (s.lang, s.name),
            for (final s in widget.all.where((s) => s.auto))
              ('~${s.lang}', '${s.name}, automatic'),
          ];
    final shown = all
        .where((x) => x.$2.toLowerCase().contains(_find) || x.$1 == _find)
        .toList();
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: YfSpace.m,
      children: [
        Text('Subtitles', style: YfType.heading.copyWith(color: c.ink)),
        if (all.length > 8)
          YfField(
            hint: 'Find a language',
            icon: Ph.magnifyingGlass,
            onChanged: (v) => setState(() => _find = v.trim().toLowerCase()),
          ),
        Flexible(
          child: ListView.builder(
            shrinkWrap: true,
            itemCount: shown.length,
            itemBuilder: (context, i) {
              final (code, name) = shown[i];
              final on = _chosen.contains(code);
              return YfPress(
                radius: YfRadii.chip,
                selected: on,
                onTap: () => setState(
                  () => on ? _chosen.remove(code) : _chosen.add(code),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 11,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          name,
                          style: YfType.strong.copyWith(color: c.ink),
                        ),
                      ),
                      Icon(
                        on ? PhFill.checkCircle : Ph.circle,
                        size: 22,
                        color: on ? c.accentText : c.inkSoft,
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
        YfPrimaryButton(
          label: _chosen.isEmpty
              ? 'No subtitles'
              : 'Use ${count(_chosen.length, 'language')}',
          onTap: () => Navigator.of(context).pop(_chosen),
        ),
      ],
    );
  }
}
