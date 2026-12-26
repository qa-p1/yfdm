/// What a link holds and how to save it.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../app/core.dart';
import '../core/models.dart';
import '../core/options.dart';
import '../core/recipe.dart';
import '../core/resolver.dart';
import 'artwork.dart';
import 'files.dart';
import 'fmt.dart' as fmt;
import 'languages.dart';
import 'quality.dart';
import 'recipe_editor.dart';
import 'sign_in.dart';
import 'words.dart';

/// Opens the sheet for [url], or starts right away when the user prefers that.
Future<void> openLink(
  BuildContext context,
  String url, {
  String? page,
  String? title,
}) async {
  final core = context.core;
  if (core.settings.oneTap && page == null && searchedWords(url) == null) {
    final known = core.downloads.isKnown(url, core.settings.defaultKind);
    if (!known) {
      core.downloads.addLinks([PlaylistEntry(title: '', url: url)]);
      showYfToast(context, 'Added to your downloads');
      return;
    }
  }
  await showYfSheet<void>(
    context,
    scrolls: false,
    builder: (_) => LinkSheet(url: url, page: page, title: title),
  );
}

class LinkSheet extends StatefulWidget {
  const LinkSheet({super.key, required this.url, this.page, this.title});
  final String url;

  /// The page the browser found [url] on, and its title.
  final String? page;
  final String? title;

  @override
  State<LinkSheet> createState() => _LinkSheetState();
}

enum _Tab { video, audio, silent, images, files }

class _LinkSheetState extends State<LinkSheet> {
  LinkResult? _r;
  _Tab _tab = _Tab.video;
  Choice? _video;
  Choice? _silent;
  Choice? _sound;
  String? _lang;
  late Recipe _recipe = context.core.settings.recipe;
  bool _more = false;
  String? _dir;
  final _name = TextEditingController();
  final _ticked = <int>{};
  bool _busyMore = false;
  bool _pickedHeight = false;

  // Playlists.
  String _find = '';
  bool _skipKnown = true;
  late final _words = searchedWords(widget.url);
  late bool _audioList = context.core.settings.audioByDefault;
  late int _height = context.core.settings.height;

  @override
  void initState() {
    super.initState();
    unawaited(_look());
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _look({int? limit, bool fresh = false}) async {
    setState(() => limit == null ? _r = null : _busyMore = true);
    LinkResult r;
    try {
      final resolver = context.core.resolver;
      r = widget.page == null
          ? await resolver.resolve(
              _words == null || limit == null
                  ? widget.url
                  : searchFor(_words, 100),
              limit: limit,
              fresh: fresh,
            )
          : await resolver.spotted(
              widget.url,
              page: widget.page!,
              title: widget.title,
            );
    } catch (e) {
      r = LinkResult(
        url: widget.url,
        kind: LinkKind.problem,
        issue: Issue.unreachable,
        detail: '$e',
      );
    }
    if (!mounted) return;
    final s = context.core.settings.choiceFor(r.site);
    setState(() {
      final more = _busyMore;
      _r = r;
      _busyMore = false;
      final tabs = _tabs(r);
      if (tabs.isNotEmpty) {
        _tab = s.audio && tabs.contains(_Tab.audio) ? _Tab.audio : tabs.first;
      }
      final want = s.height == 0 ? 99999 : s.height;
      _video = nearest(r.video, want);
      _silent = nearest(r.videoOnly, want);
      // Of a search one or two are wanted, of a playlist mostly all.
      if (r.kind == LinkKind.playlist && _words == null) {
        _ticked
          ..clear()
          ..addAll([for (var i = 0; i < r.entries.length; i++) i]);
      }
      if (r.kind == LinkKind.playlist && !more) {
        _audioList = s.audio;
        _height = s.height;
      }
      // Only what this video has can be ticked here.
      if (r.subtitles.isNotEmpty) {
        _recipe = _recipe.copyWith(
          subtitles: _recipe.subtitles
              .where(
                (w) => r.subtitles.any(
                  (x) =>
                      x.lang == w.replaceFirst('~', '') &&
                      x.auto == w.startsWith('~'),
                ),
              )
              .toList(),
        );
      }
    });
  }

  static List<_Tab> _tabs(LinkResult r) => [
    if (r.video.isNotEmpty) _Tab.video,
    if (r.audio.isNotEmpty) _Tab.audio,
    if (r.videoOnly.isNotEmpty) _Tab.silent,
    if (r.images.isNotEmpty && !r.hasMedia) _Tab.images,
    if (r.files.isNotEmpty && !r.hasMedia) _Tab.files,
  ];

  /// The choice with the codec, frame rate and language on top of the height.
  Choice? get _choice {
    final r = _r!;
    switch (_tab) {
      case _Tab.audio:
        return r.formats?.audio(
              lang: _lang,
              richest: _recipe.sound != SoundFormat.original,
            ) ??
            _sound ??
            r.audio.firstOrNull;
      case _Tab.silent:
        return _silent;
      case _Tab.video:
        final v = _video;
        final f = r.formats, h = v?.height;
        if (v == null || f == null || h == null || _lang == null) return v;
        final bits = v.key.split(':');
        return f.video(
              h,
              pick: bits.length > 2 && !bits[2].startsWith('@')
                  ? bits[2]
                  : null,
              lang: _lang,
            ) ??
            v;
      case _Tab.images || _Tab.files:
        return null;
    }
  }

  void _start() {
    final d = context.core.downloads;
    final r = _r!;
    if (_tab == _Tab.images || _tab == _Tab.files) {
      final list = _tab == _Tab.images ? r.images : r.files;
      for (final i in _ticked.toList()..sort()) {
        d.add(r, list[i], dir: _dir);
      }
    } else {
      final c = _choice;
      if (c == null) return;
      final name = _name.text.trim();
      if (r.video.isNotEmpty && r.audio.isNotEmpty && _tab != _Tab.silent) {
        context.core.settings.rememberChoice(
          r.site,
          audio: _tab == _Tab.audio,
          // Only what was picked: this one may just not have more.
          height: _tab == _Tab.video && _pickedHeight ? c.height : null,
        );
      }
      d.add(r, c, recipe: _recipe, name: name.isEmpty ? null : name, dir: _dir);
    }
    _close('Added to your downloads');
  }

  void _close(String say) {
    final page = Navigator.of(context).context;
    Navigator.of(context).pop();
    showYfToast(page, say);
  }

  void _addList() {
    final r = _r!;
    final picked = _ticked.toList()..sort();
    context.core.settings.rememberChoice(
      r.site,
      audio: _audioList,
      height: _audioList ? null : _height,
    );
    final search = _words != null;
    final n = context.core.downloads.addLinks(
      [for (final i in picked) r.entries[i]],
      kind: _audioList ? ChoiceKind.audio : ChoiceKind.video,
      key: _audioList ? 'a:best' : keyForHeight(_height),
      recipe: _recipe,
      // What a search found belongs together no more than its words do.
      playlist: search ? null : r.title,
      site: r.site,
      skipKnown: _skipKnown,
      numbers: search ? null : [for (final i in picked) i + 1],
      count: search ? null : r.entries.length,
    );
    _close(
      n == 0
          ? 'You already have all of these'
          : '${count(n, 'download')} added',
    );
  }

  @override
  Widget build(BuildContext context) {
    final r = _r;
    return AnimatedSize(
      duration: context.yfCalm ? Duration.zero : YfMotion.standard,
      curve: YfMotion.curve,
      alignment: Alignment.topCenter,
      child: r == null
          ? _Looking(
              host: hostLabel(widget.url),
              title: _words == null ? 'Looking at the link' : 'Searching',
            )
          : r.kind == LinkKind.playlist
          ? _playlist(context, r)
          : r.kind == LinkKind.problem
          ? _problem(context, r)
          : _single(context, r),
    );
  }

  // ---- one thing ----------------------------------------------------------

  Widget _single(BuildContext context, LinkResult r) {
    final c = context.yf;
    final tabs = _tabs(r);
    final media =
        _tab == _Tab.video || _tab == _Tab.audio || _tab == _Tab.silent;
    final choice = media ? _choice : null;
    final nothing = tabs.isEmpty;
    final kind = switch (_tab) {
      _Tab.audio => ChoiceKind.audio,
      _Tab.silent => ChoiceKind.videoOnly,
      _ => ChoiceKind.video,
    };
    final known =
        media && !nothing && context.core.downloads.isKnown(r.url, kind);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Flexible(
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: YfSpace.l,
              children: [
                _Header(r: r),
                if (known)
                  const _Note(
                    Ph.checkCircle,
                    'You already downloaded this. It will be saved again.',
                  ),
                if (r.issue != null) _IssueCard(r: r, onSignIn: _signIn),
                if (tabs.length > 1)
                  YfSegmented<_Tab>(
                    values: tabs,
                    labels: [
                      for (final t in tabs)
                        switch (t) {
                          _Tab.video => 'Video',
                          _Tab.audio => 'Audio',
                          _Tab.silent => 'No sound',
                          _Tab.images => 'Pictures',
                          _Tab.files => 'Files',
                        },
                    ],
                    value: _tab,
                    onChanged: (t) => setState(() {
                      _tab = t;
                      _ticked.clear();
                    }),
                  ),
                if (_tab == _Tab.video && r.video.isNotEmpty)
                  QualityGrid(
                    choices: r.video,
                    selected: _match(r.video, _video),
                    onSelect: (x) => setState(() {
                      _video = x;
                      _pickedHeight = true;
                    }),
                  ),
                if (_tab == _Tab.silent)
                  QualityGrid(
                    choices: r.videoOnly,
                    selected: _match(r.videoOnly, _silent),
                    onSelect: (x) => setState(() => _silent = x),
                  ),
                if (_tab == _Tab.audio &&
                    r.formats == null &&
                    r.audio.length > 1)
                  QualityGrid(
                    choices: r.audio,
                    selected: _sound ?? r.audio.first,
                    onSelect: (x) => setState(() => _sound = x),
                  ),
                if (_tab == _Tab.audio)
                  SoundChooser(
                    recipe: _recipe,
                    onChanged: (x) => setState(() => _recipe = x),
                  ),
                if (_tab == _Tab.images && r.images.isNotEmpty)
                  _ImageGrid(
                    images: r.images,
                    ticked: _ticked,
                    onTap: (i) => setState(
                      () => _ticked.contains(i)
                          ? _ticked.remove(i)
                          : _ticked.add(i),
                    ),
                  ),
                if (_tab == _Tab.files && r.files.isNotEmpty)
                  _FileList(
                    files: r.files,
                    ticked: _ticked,
                    onTap: (i) => setState(
                      () => _ticked.contains(i)
                          ? _ticked.remove(i)
                          : _ticked.add(i),
                    ),
                  ),
                if (choice != null && !choice.shows)
                  const _Note(
                    Ph.info,
                    'This device can\'t show this kind of video or keep it in '
                    'Photos. An app like VLC plays it.',
                  ),
                if (choice != null && !nothing) ...[
                  if (r.isLive ||
                      (_tab == _Tab.audio
                          ? choice.detail.isNotEmpty
                          : choice.size != null))
                    Text(
                      [
                        if (_tab != _Tab.audio && choice.size != null)
                          '${choice.detail}. '
                        else if (_tab == _Tab.audio && choice.detail.isNotEmpty)
                          'From ${choice.detail}. ',
                        if (r.isLive) 'Live: it records until the stream ends or you stop it.',
                      ].join().trim(),
                      style: YfType.caption.copyWith(color: c.inkSoft),
                    ),
                  if (_more)
                    _options(context, r, kind)
                  else
                    YfQuietButton(
                      label: 'More choices',
                      icon: Ph.slidersHorizontal,
                      onTap: () => setState(() => _more = true),
                    ),
                ],
                if (r.page != null && !r.hasMedia)
                  YfRow(
                    icon: Ph.browser,
                    title: 'Save the whole page',
                    detail: r.page!.detail,
                    onTap: () {
                      context.core.downloads.add(r, r.page!);
                      _close('Saving the page');
                    },
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: YfSpace.l),
        if (!nothing)
          media
              ? YfPrimaryButton(
                  label: switch (_tab) {
                    _Tab.audio =>
                      _recipe.sound == SoundFormat.original
                          ? 'Download audio'
                          : 'Download ${_recipe.sound.label}',
                    _ =>
                      r.isLive
                          ? 'Record${named(choice)}'
                          : 'Download${named(choice)}',
                  },
                  icon: r.isLive ? PhFill.record : PhBold.arrowDown,
                  // Another format has another size.
                  trailing:
                      choice?.size == null ||
                          _recipe.trimmed ||
                          (_tab == _Tab.audio &&
                              _recipe.sound != SoundFormat.original)
                      ? null
                      : fmt.bytes(choice!.size),
                  onTap: choice == null ? null : _start,
                )
              : _tickedButton(context, r),
      ],
    );
  }

  /// The tile for a choice that may carry a codec on top.
  static Choice? _match(List<Choice> list, Choice? c) => list
      .where((x) => x.height == c?.height && (x.height != null || x == c))
      .firstOrNull;

  Widget _tickedButton(BuildContext context, LinkResult r) {
    final list = _tab == _Tab.images ? r.images : r.files;
    final word = _tab == _Tab.images ? 'picture' : 'file';
    if (list.length == 1 && _ticked.isEmpty) _ticked.add(0);
    if (_ticked.isEmpty) {
      return YfPrimaryButton(
        label: 'Select all ${list.length}',
        icon: Ph.checks,
        onTap: () => setState(
          () => _ticked.addAll([for (var i = 0; i < list.length; i++) i]),
        ),
      );
    }
    final size = _ticked.fold<int>(0, (s, i) => s + (list[i].size ?? 0));
    return YfPrimaryButton(
      label: list.length == 1
          ? 'Download'
          : 'Download ${count(_ticked.length, word)}',
      icon: PhBold.arrowDown,
      trailing: size == 0 ? null : fmt.bytes(size),
      onTap: _start,
    );
  }

  Widget _options(BuildContext context, LinkResult r, ChoiceKind kind) {
    final f = r.formats;
    final current = _tab == _Tab.silent ? _silent : _video;
    final h = current?.height;
    final picks = f == null || h == null || _tab == _Tab.audio
        ? const <dynamic>[]
        : f.picks(h, silentOnly: _tab == _Tab.silent);
    final bits = current?.key.split(':') ?? const [];
    final pick = bits.length > 2 ? bits[2] : null;
    final sounds = f?.sounds ?? const [];
    final folder = _dir ?? context.core.downloads.folderFor(kind);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: YfSpace.l,
      children: [
        if (picks.length > 1)
          Labelled(
            'Picture',
            child: YfChips<String>(
              inCard: true,
              choices: [
                for (final x in f!.picks(h!, silentOnly: _tab == _Tab.silent))
                  YfChoice(x.id, x.label),
              ],
              value:
                  pick ?? f.picks(h, silentOnly: _tab == _Tab.silent).first.id,
              onChanged: (id) => setState(
                () => _tab == _Tab.silent
                    ? _silent = f.silent(h, pick: id)
                    : _video = f.video(h, pick: id),
              ),
            ),
          ),
        if (sounds.length > 1 && _tab != _Tab.silent)
          Labelled(
            'Language',
            child: YfChips<String?>(
              inCard: true,
              choices: [
                for (final s in sounds)
                  YfChoice(
                    s.lang,
                    s.lang == null
                        ? 'Original'
                        : '${languageName(s.lang!)}${s.original ? ', original' : ''}',
                  ),
              ],
              value: _lang ?? sounds.first.lang,
              onChanged: (l) => setState(() => _lang = l),
            ),
          ),
        RecipeEditor(
          recipe: _recipe,
          kind: kind,
          link: r,
          onChanged: (x) => setState(() {
            final open = x.box == VideoBox.webm && _recipe.box != VideoBox.webm;
            _recipe = x;
            if (open && f != null && h != null && _tab == _Tab.video) {
              final p = f
                  .picks(h)
                  .where((p) => p.codec == 'VP9' || p.codec == 'AV1')
                  .firstOrNull;
              if (p != null) _video = f.video(h, pick: p.id);
            }
          }),
        ),
        Labelled(
          'Name',
          child: YfField(
            controller: _name,
            hint: r.title ?? 'As the site calls it',
          ),
        ),
        if (r.thumbnail != null || r.subtitles.isNotEmpty)
          Labelled(
            'Without the video',
            child: YfChips<Object>(
              inCard: true,
              choices: [
                if (r.thumbnail != null)
                  const YfChoice('cover', 'Cover picture', icon: Ph.image),
                for (final s in r.subtitles.take(6))
                  YfChoice(
                    s,
                    'Subtitles, ${s.name}${s.auto ? ', automatic' : ''}',
                    icon: Ph.subtitles,
                  ),
              ],
              value: null,
              onChanged: (x) =>
                  _only(x is Subtitle ? subtitleAlone(r, x) : coverAlone(r)),
            ),
          ),
        if (canChooseFolder)
          YfRow(
            icon: Ph.folder,
            title: 'Folder',
            detail: folder,
            onTap: () async {
              final d = await chooseFolder(context);
              if (d != null) setState(() => _dir = d);
            },
          ),
      ],
    );
  }

  void _only(LinkResult r) {
    context.core.downloads.add(r, r.files.single, dir: _dir);
    showYfToast(
      Navigator.of(context).context,
      '${r.files.single.label} added to your downloads',
    );
  }

  // ---- a list -------------------------------------------------------------

  Widget _playlist(BuildContext context, LinkResult r) {
    final c = context.yf;
    final shown = [
      for (var i = 0; i < r.entries.length; i++)
        if (_find.isEmpty || r.entries[i].title.toLowerCase().contains(_find))
          i,
    ];
    final all = shown.isNotEmpty && shown.every(_ticked.contains);
    final followed = context.core.follows.isFollowed(r.url);
    final more = _words == null ? r.more : r.entries.length == 20;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Flexible(
          child: CustomScrollView(
            shrinkWrap: true,
            slivers: [
              SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: YfSpace.m,
                  children: [
                    Text(
                      _words ?? r.title ?? 'Playlist',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: YfType.heading.copyWith(color: c.ink),
                    ),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            [
                              ?r.site,
                              ?r.uploader,
                              '${r.entries.length}${r.more ? ' or more' : ''} ${_words == null ? 'items' : 'found'}',
                            ].join(', '),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: YfType.caption.copyWith(color: c.inkSoft),
                          ),
                        ),
                        if (_words == null)
                          YfQuietButton(
                            label: followed ? 'Following' : 'Follow',
                            icon: followed ? PhFill.bell : Ph.bell,
                            expand: false,
                            onTap: followed
                                ? null
                                : () {
                                    context.core.follows.add(
                                      r,
                                      kind: _audioList
                                          ? ChoiceKind.audio
                                          : ChoiceKind.video,
                                      key: _audioList
                                          ? 'a:best'
                                          : keyForHeight(_height),
                                      recipe: _recipe,
                                    );
                                    setState(() {});
                                    showYfToast(
                                      context,
                                      'New items will download by themselves',
                                    );
                                  },
                          ),
                      ],
                    ),
                    YfSegmented<bool>(
                      values: const [false, true],
                      labels: const ['Video', 'Audio'],
                      value: _audioList,
                      onChanged: (v) => setState(() => _audioList = v),
                    ),
                    if (_audioList)
                      SoundChooser(
                        recipe: _recipe,
                        onChanged: (x) => setState(() => _recipe = x),
                      )
                    else
                      HeightChips(
                        value: _height,
                        onChanged: (h) => setState(() => _height = h),
                      ),
                    YfSwitchRow(
                      icon: Ph.checks,
                      title: 'Leave out what you have',
                      value: _skipKnown,
                      onChanged: (v) => setState(() => _skipKnown = v),
                    ),
                    if (r.entries.length > 6)
                      YfField(
                        hint: 'Find in the list',
                        icon: Ph.magnifyingGlass,
                        onChanged: (v) =>
                            setState(() => _find = v.trim().toLowerCase()),
                      ),
                    Row(
                      children: [
                        Expanded(
                          child: YfPress(
                            radius: YfRadii.chip,
                            onTap: () => setState(
                              () => all
                                  ? _ticked.removeAll(shown)
                                  : _ticked.addAll(shown),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                vertical: 11,
                                horizontal: 6,
                              ),
                              child: Row(
                                spacing: YfSpace.m,
                                children: [
                                  Icon(
                                    all ? PhFill.checkCircle : Ph.circle,
                                    size: 22,
                                    color: all ? c.accentText : c.inkSoft,
                                  ),
                                  Text(
                                    all ? 'Select none' : 'Select all',
                                    style: YfType.strong.copyWith(color: c.ink),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                        if (r.entries.length > 6 && _words == null)
                          YfQuietButton(
                            label: 'Range',
                            icon: Ph.listNumbers,
                            expand: false,
                            onTap: () => _range(r.entries.length),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              SliverList.builder(
                itemCount: shown.length + (more ? 1 : 0),
                itemBuilder: (context, n) {
                  if (n == shown.length) {
                    return Padding(
                      padding: const EdgeInsets.only(top: YfSpace.s),
                      child: YfQuietButton(
                        label: _busyMore
                            ? 'Reading the rest'
                            : _words == null
                            ? 'Read the whole list'
                            : 'Find more',
                        icon: Ph.arrowDown,
                        onTap: _busyMore ? null : () => _look(limit: 10000),
                      ),
                    );
                  }
                  final i = shown[n];
                  final e = r.entries[i];
                  final on = _ticked.contains(i);
                  return YfPress(
                    radius: YfRadii.chip,
                    selected: on,
                    onTap: () =>
                        setState(() => on ? _ticked.remove(i) : _ticked.add(i)),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        vertical: 7,
                        horizontal: 6,
                      ),
                      child: Row(
                        spacing: YfSpace.m,
                        children: [
                          Icon(
                            on ? PhFill.checkCircle : Ph.circle,
                            size: 22,
                            color: on ? c.accentText : c.inkSoft,
                          ),
                          Artwork(
                            url: e.thumbnail,
                            icon: Ph.filmStrip,
                            size: 40,
                            radius: YfRadii.pill,
                          ),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  e.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: YfType.strong.copyWith(color: c.ink),
                                ),
                                Text(
                                  [
                                    if (_words == null) '${i + 1}',
                                    if (e.duration != null)
                                      fmt.duration(e.duration),
                                    if (_words != null) ?e.uploader,
                                  ].join(', '),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: YfType.caption.copyWith(
                                    color: c.inkSoft,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: YfSpace.l),
        YfPrimaryButton(
          label: _ticked.isEmpty
              ? 'Tick what you want'
              : 'Download ${count(_ticked.length, 'item')}',
          icon: PhBold.arrowDown,
          onTap: _ticked.isEmpty ? null : _addList,
        ),
      ],
    );
  }

  Future<void> _range(int n) async {
    final text = TextEditingController();
    final picked = await showYfSheet<Set<int>>(
      context,
      builder: (context) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: YfSpace.m,
        children: [
          Text(
            'Which numbers?',
            style: YfType.heading.copyWith(color: context.yf.ink),
          ),
          YfField(
            controller: text,
            hint: '1-20, 25, 30-',
            autofocus: true,
            onSubmitted: (v) => Navigator.of(context).pop(parseRange(v, n)),
          ),
          YfPrimaryButton(
            label: 'Tick these',
            onTap: () => Navigator.of(context).pop(parseRange(text.text, n)),
          ),
        ],
      ),
    );
    text.dispose();
    if (picked != null && picked.isNotEmpty && mounted) {
      setState(
        () => _ticked
          ..clear()
          ..addAll(picked),
      );
    }
  }

  // ---- nothing ------------------------------------------------------------

  Widget _problem(BuildContext context, LinkResult r) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: YfSpace.l,
    children: [
      Text(
        hostLabel(r.url),
        style: YfType.caption.copyWith(color: context.yf.inkSoft),
      ),
      _IssueCard(r: r, onSignIn: null),
      if (r.issue == Issue.signIn)
        YfPrimaryButton(
          label: 'Sign in to ${hostLabel(r.url)}',
          icon: Ph.userCircle,
          onTap: _signIn,
        )
      else
        YfPrimaryButton(
          label: 'Try again',
          icon: PhBold.arrowClockwise,
          onTap: _look,
        ),
    ],
  );

  Future<void> _signIn() async {
    if (await signInFor(context, widget.url) && mounted) {
      await _look(fresh: true);
    }
  }
}

/// Only the cover of what [r] shows, as a download of its own.
LinkResult coverAlone(LinkResult r) => _alone(
  r,
  r.thumbnail!,
  ChoiceKind.image,
  'Cover picture',
  '${r.title ?? hostLabel(r.url)} (cover)',
  const {'jpg', 'jpeg', 'png', 'webp', 'gif', 'avif'},
  'jpg',
);

/// Only one language of its subtitles, as the site has them.
LinkResult subtitleAlone(LinkResult r, Subtitle s) => _alone(
  r,
  s.url,
  ChoiceKind.file,
  'Subtitles',
  '${r.title ?? hostLabel(r.url)}.${s.lang}',
  {s.ext},
  s.ext,
);

LinkResult _alone(
  LinkResult r,
  String url,
  ChoiceKind kind,
  String label,
  String name,
  Set<String> exts,
  String otherwise,
) {
  final e = (Uri.tryParse(url)?.path.split('.').last ?? '').toLowerCase();
  final ext = exts.contains(e) ? e : otherwise;
  return LinkResult(
    url: url,
    kind: LinkKind.file,
    title: name,
    site: r.site,
    thumbnail: r.thumbnail,
    files: [
      Choice(
        key: 'file',
        kind: kind,
        label: label,
        detail: ext.toUpperCase(),
        url: url,
        name: name,
        plan: EnginePlan(
          parts: [PartData(kind: PartKindData.http, url: url, ext: ext)],
          ext: ext,
        ),
      ),
    ],
  );
}

/// " 1080p" for a button; nothing when there was only one to take.
String named(Choice? c) =>
    c == null || c.label.isEmpty || c.label == 'Best' ? '' : ' ${c.label}';

/// "1-20, 25, 30-" as positions counted from 0.
Set<int> parseRange(String s, int n) {
  final out = <int>{};
  for (final part in s.split(',')) {
    final m = RegExp(r'^\s*(\d*)\s*(-?)\s*(\d*)\s*$').firstMatch(part);
    if (m == null || m[0]!.trim().isEmpty) continue;
    final from = int.tryParse(m[1]!) ?? 1;
    final to = m[2]!.isEmpty ? from : int.tryParse(m[3]!) ?? n;
    for (var i = math.max(from, 1); i <= math.min(to, n); i++) {
      out.add(i - 1);
    }
  }
  return out;
}

class _Header extends StatelessWidget {
  const _Header({required this.r});
  final LinkResult r;

  @override
  Widget build(BuildContext context) {
    final c = context.yf;
    final d = fmt.duration(r.duration);
    final wide = r.thumbnail?.isNotEmpty ?? false;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: YfSpace.m,
      children: [
        if (wide)
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 220),
            child: AspectRatio(
              aspectRatio: 16 / 9,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Artwork(
                    url: r.thumbnail,
                    icon: Ph.filmStrip,
                    radius: YfRadii.card,
                  ),
                  if (d.isNotEmpty || r.isLive)
                    Positioned(
                      right: 10,
                      bottom: 10,
                      child: r.isLive
                          ? const YfLive('Live')
                          : YfPill(d, onPicture: true),
                    ),
                ],
              ),
            ),
          ),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 5,
          children: [
            Text(
              r.title ?? hostLabel(r.url),
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: YfType.title.copyWith(color: c.ink),
            ),
            Text(
              {r.site ?? hostLabel(r.url), ?r.uploader}.join(', '),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: YfType.caption.copyWith(color: c.inkSoft),
            ),
          ],
        ),
      ],
    );
  }
}

class _Note extends StatelessWidget {
  const _Note(this.icon, this.text);
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final c = context.yf;
    return YfCard(
      color: c.accentSoft,
      radius: YfRadii.quiet,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Row(
        spacing: YfSpace.m,
        children: [
          Icon(icon, size: 20, color: c.accentText),
          Expanded(
            child: Text(
              text,
              style: YfType.caption.copyWith(color: c.accentText),
            ),
          ),
        ],
      ),
    );
  }
}

class _IssueCard extends StatelessWidget {
  const _IssueCard({required this.r, required this.onSignIn});
  final LinkResult r;
  final VoidCallback? onSignIn;

  @override
  Widget build(BuildContext context) {
    final c = context.yf;
    final i = r.issue ?? Issue.nothingFound;
    return YfCard(
      color: c.raised,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: YfSpace.m,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: YfSpace.m,
            children: [
              YfBadge(switch (i) {
                Issue.signIn => Ph.userCircle,
                Issue.busy => Ph.clock,
                Issue.region => Ph.globe,
                Issue.gone => Ph.ghost,
                Issue.unreachable => Ph.wifiSlash,
                Issue.nothingFound => Ph.magnifyingGlass,
                Issue.protected => Ph.lockKey,
              }),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 3,
                  children: [
                    Text(
                      issueTitle(i),
                      style: YfType.title.copyWith(color: c.ink),
                    ),
                    Text(
                      problemHelp(i),
                      style: YfType.body.copyWith(color: c.inkSoft),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (r.detail != null)
            YfQuietButton(
              label: 'Copy details',
              icon: Ph.copy,
              onPage: true,
              onTap: () {
                Clipboard.setData(
                  ClipboardData(
                    text:
                        'yfdm ${context.core.version}\n${r.url}\n${i.name}\n${r.detail}',
                  ),
                );
                showYfToast(context, 'Details copied');
              },
            ),
          if (i == Issue.signIn && onSignIn != null)
            YfQuietButton(
              label: 'Sign in to ${hostLabel(r.url)}',
              icon: Ph.userCircle,
              onPage: true,
              onTap: onSignIn,
            ),
        ],
      ),
    );
  }
}

class _ImageGrid extends StatelessWidget {
  const _ImageGrid({
    required this.images,
    required this.ticked,
    required this.onTap,
  });
  final List<Choice> images;
  final Set<int> ticked;
  final ValueChanged<int> onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.yf;
    return GridView.builder(
      shrinkWrap: true,
      primary: false,
      padding: EdgeInsets.zero,
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 130,
        mainAxisSpacing: 8,
        crossAxisSpacing: 8,
      ),
      itemCount: images.length,
      itemBuilder: (context, i) {
        final on = ticked.contains(i);
        return YfPress(
          radius: YfRadii.badge,
          selected: on,
          label: images[i].label,
          onTap: () => onTap(i),
          child: Stack(
            fit: StackFit.expand,
            children: [
              Artwork(
                url: images[i].url,
                icon: Ph.image,
                radius: YfRadii.badge,
              ),
              if (on)
                DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(YfRadii.badge),
                    border: Border.all(color: c.accent, width: 3),
                  ),
                ),
              Positioned(
                right: 6,
                top: 6,
                child: on
                    ? DecoratedBox(
                        decoration: BoxDecoration(
                          color: c.surface,
                          shape: BoxShape.circle,
                        ),
                        child: Icon(
                          PhFill.checkCircle,
                          size: 24,
                          color: c.accent,
                        ),
                      )
                    : const SizedBox(),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _FileList extends StatelessWidget {
  const _FileList({
    required this.files,
    required this.ticked,
    required this.onTap,
  });
  final List<Choice> files;
  final Set<int> ticked;
  final ValueChanged<int> onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.yf;
    final one = files.length == 1;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < files.length; i++)
          YfRow(
            icon: iconFor(files[i].kind, ext: files[i].detail),
            title: files[i].label,
            detail: [
              files[i].detail,
              fmt.bytes(files[i].size),
            ].where((s) => s.isNotEmpty).join(', '),
            trailing: one
                ? const SizedBox()
                : Icon(
                    ticked.contains(i) ? PhFill.checkCircle : Ph.circle,
                    size: 22,
                    color: ticked.contains(i) ? c.accentText : c.inkSoft,
                  ),
            onTap: one ? null : () => onTap(i),
          ),
      ],
    );
  }
}

/// A calm swell while the link is looked at.
class _Looking extends StatefulWidget {
  const _Looking({required this.host, required this.title});
  final String host;
  final String title;

  @override
  State<_Looking> createState() => _LookingState();
}

class _LookingState extends State<_Looking>
    with SingleTickerProviderStateMixin {
  late final _wave = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1800),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    context.yfCalm ? _wave.stop() : _wave.repeat();
  }

  @override
  void dispose() {
    _wave.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.yf;
    return Semantics(
      liveRegion: true,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: YfSpace.l,
        children: [
          SizedBox(
            height: 120,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(YfRadii.card),
              child: CustomPaint(
                painter: _SwellPainter(_wave, c.accent, c.raised),
              ),
            ),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 5,
            children: [
              Text(widget.title, style: YfType.title.copyWith(color: c.ink)),
              Text(
                widget.host,
                style: YfType.caption.copyWith(color: c.inkSoft),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _SwellPainter extends CustomPainter {
  _SwellPainter(this.t, this.accent, this.ground) : super(repaint: t);
  final Animation<double> t;
  final Color accent;
  final Color ground;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = ground);
    for (var k = 0; k < 3; k++) {
      final path = Path()..moveTo(0, size.height);
      for (var x = 0.0; x <= size.width; x += 6) {
        final phase =
            (x / size.width * (1.4 + k * 0.4) + t.value + k * 0.3) *
            2 *
            math.pi;
        path.lineTo(x, size.height * (0.52 + k * 0.13) + math.sin(phase) * 9);
      }
      path.lineTo(size.width, size.height);
      canvas.drawPath(
        path,
        Paint()..color = accent.withValues(alpha: 0.16 + k * 0.12),
      );
    }
  }

  @override
  bool shouldRepaint(_SwellPainter old) => old.accent != accent;
}
