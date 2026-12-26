import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../app/core.dart';
import '../core/downloads.dart';
import '../core/models.dart';
import 'artwork.dart';
import 'files.dart';
import 'fmt.dart' as fmt;
import 'home.dart' show pushPage;
import 'item_sheet.dart';
import 'item_tile.dart';
import 'link_sheet.dart';
import 'words.dart';

enum LibraryFilter { all, video, audio, images, files, failed }

enum LibrarySort { newest, oldest, name, size }

/// The finished downloads that match, in order. Kept apart from the screen
/// so it can be tested.
List<DownloadItem> librarySelection(
  List<DownloadItem> items, {
  LibraryFilter filter = LibraryFilter.all,
  LibrarySort sort = LibrarySort.newest,
  String find = '',
}) {
  final words = find.toLowerCase().split(' ').where((w) => w.isNotEmpty);
  final out = items.where((i) {
    if (filter == LibraryFilter.failed
        ? i.state != ItemState.failed
        : i.state != ItemState.done)
      return false;
    final k = kindOf(i);
    final fits = switch (filter) {
      LibraryFilter.all || LibraryFilter.failed => true,
      LibraryFilter.video => k == ChoiceKind.video || k == ChoiceKind.videoOnly,
      LibraryFilter.audio => k == ChoiceKind.audio,
      LibraryFilter.images => k == ChoiceKind.image,
      LibraryFilter.files => k == ChoiceKind.file || k == ChoiceKind.page,
    };
    if (!fits) return false;
    final about =
        '${i.title} ${i.about.uploader ?? ''} ${i.about.artist ?? ''} ${i.about.playlist ?? ''} ${i.site ?? ''}'
            .toLowerCase();
    return words.every(about.contains);
  }).toList();
  DateTime at(DownloadItem i) => i.finished ?? i.created;
  return out..sort(
    (a, b) => switch (sort) {
      LibrarySort.newest => at(b).compareTo(at(a)),
      LibrarySort.oldest => at(a).compareTo(at(b)),
      LibrarySort.name => a.title.toLowerCase().compareTo(
        b.title.toLowerCase(),
      ),
      LibrarySort.size => b.done.compareTo(a.done),
    },
  );
}

class LibraryPage extends StatefulWidget {
  const LibraryPage({super.key});

  @override
  State<LibraryPage> createState() => _LibraryPageState();
}

class _LibraryPageState extends State<LibraryPage> {
  LibraryFilter _filter = LibraryFilter.all;
  LibrarySort _sort = LibrarySort.newest;
  String _find = '';

  /// Null when nothing is being selected.
  Set<String>? _picked;

  void _toggle(String id) => setState(() {
    final p = _picked ??= {};
    if (!p.remove(id)) p.add(id);
  });

  @override
  Widget build(BuildContext context) {
    final d = context.core.downloads;
    return ListenableBuilder(
      listenable: d,
      builder: (context, _) {
        final c = context.yf;
        final shown = librarySelection(
          d.items,
          filter: _filter,
          sort: _sort,
          find: _find,
        );
        final any = d.items.any(
          (i) => i.state == ItemState.done || i.state == ItemState.failed,
        );
        final picked = _picked;
        final chosen = picked == null
            ? const <DownloadItem>[]
            : [
                for (final i in d.items)
                  if (picked.contains(i.id)) i,
              ];
        final failed = d.items.any((i) => i.state == ItemState.failed);
        return PopScope(
          canPop: picked == null,
          onPopInvokedWithResult: (did, _) {
            if (!did) setState(() => _picked = null);
          },
          child: CallbackShortcuts(
            bindings: {
              const SingleActivator(LogicalKeyboardKey.escape): () =>
                  setState(() => _picked = null),
              if (picked != null)
                const SingleActivator(LogicalKeyboardKey.delete): () =>
                    _delete(chosen),
            },
            child: YfPage(
              title: picked == null ? 'Library' : '${picked.length} selected',
              back: Navigator.of(context).canPop() || picked != null,
              maxWidth: context.yfWide ? 760 : YfSize.pageMax,
              actions: [
                if (picked != null)
                  YfIconButton(
                    icon: Ph.checks,
                    label: 'Select all',
                    color: c.surface,
                    onTap: () => setState(
                      () => _picked = picked.length == shown.length
                          ? {}
                          : shown.map((i) => i.id).toSet(),
                    ),
                  )
                else ...[
                  if (any)
                    YfIconButton(
                      icon: Ph.checkSquare,
                      label: 'Select',
                      color: c.surface,
                      onTap: () => setState(() => _picked = {}),
                    ),
                  YfIconButton(
                    icon: Ph.clockCounterClockwise,
                    label: 'History',
                    color: c.surface,
                    onTap: () => pushPage(context, const HistoryPage()),
                  ),
                ],
              ],
              bottom: chosen.isEmpty
                  ? null
                  : _Actions(
                      items: chosen,
                      onDelete: () => _delete(chosen),
                      onDone: () => setState(() => _picked = null),
                    ),
              itemCount: shown.length,
              itemBuilder: (context, n) {
                final i = shown[n];
                return ItemTile(
                  key: ValueKey(i.id),
                  item: i,
                  hold: null,
                  selected: picked?.contains(i.id),
                  onTap: picked != null
                      ? () => _toggle(i.id)
                      : () => i.state == ItemState.done
                            ? openItem(context, i)
                            : showItemSheet(context, i),
                  onMenu: () => _toggle(i.id),
                  onAction: () => primaryAction(context, i),
                );
              },
              children: [
                if (!any)
                  const Padding(
                    padding: EdgeInsets.only(top: 60),
                    child: YfEmpty(
                      icon: Ph.books,
                      title: 'Nothing here yet',
                      detail: 'Finished downloads collect here, ready to open, share or sort.',
                    ),
                  )
                else ...[
                  YfField(
                    hint: 'Find a download',
                    icon: Ph.magnifyingGlass,
                    onPage: true,
                    onChanged: (v) => setState(() => _find = v),
                  ),
                  YfChips<LibraryFilter>(
                    scroll: true,
                    choices: [
                      const YfChoice(LibraryFilter.all, 'All'),
                      const YfChoice(
                        LibraryFilter.video,
                        'Video',
                        icon: Ph.filmStrip,
                      ),
                      const YfChoice(
                        LibraryFilter.audio,
                        'Audio',
                        icon: Ph.waveform,
                      ),
                      const YfChoice(
                        LibraryFilter.images,
                        'Pictures',
                        icon: Ph.image,
                      ),
                      const YfChoice(
                        LibraryFilter.files,
                        'Files',
                        icon: Ph.file,
                      ),
                      if (failed)
                        const YfChoice(
                          LibraryFilter.failed,
                          'Failed',
                          icon: Ph.warning,
                        ),
                    ],
                    value: _filter,
                    onChanged: (f) => setState(() => _filter = f),
                  ),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          [
                            count(shown.length, 'item'),
                            fmt.bytes(
                              shown.fold<int>(
                                0,
                                (s, i) =>
                                    s +
                                    (i.state == ItemState.done ? i.done : 0),
                              ),
                            ),
                          ].where((s) => s.isNotEmpty).join(', '),
                          style: YfType.caption.copyWith(color: c.inkSoft),
                        ),
                      ),
                      YfQuietButton(
                        label: switch (_sort) {
                          LibrarySort.newest => 'Newest first',
                          LibrarySort.oldest => 'Oldest first',
                          LibrarySort.name => 'By name',
                          LibrarySort.size => 'Biggest first',
                        },
                        icon: Ph.sortAscending,
                        expand: false,
                        onPage: true,
                        onTap: () => setState(
                          () => _sort =
                              LibrarySort.values[(_sort.index + 1) %
                                  LibrarySort.values.length],
                        ),
                      ),
                    ],
                  ),
                  if (shown.isEmpty)
                    const YfEmpty(
                      icon: Ph.magnifyingGlass,
                      title: 'Nothing matches',
                      detail: 'Try another word or filter.',
                    ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _delete(List<DownloadItem> items) async {
    if (items.isEmpty) return;
    await confirmDelete(context, items);
    if (mounted) setState(() => _picked = null);
  }
}

class _Actions extends StatelessWidget {
  const _Actions({
    required this.items,
    required this.onDelete,
    required this.onDone,
  });
  final List<DownloadItem> items;
  final VoidCallback onDelete;
  final VoidCallback onDone;

  @override
  Widget build(BuildContext context) {
    final d = context.core.downloads;
    final failed = items.any((i) => i.state == ItemState.failed);
    Widget act(IconData icon, String label, VoidCallback f) => Expanded(
      child: YfPress(
        onTap: f,
        radius: YfRadii.quiet,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 9),
          child: Column(
            spacing: 4,
            children: [
              Icon(icon, size: 21, color: context.yf.ink),
              Text(
                label,
                maxLines: 1,
                style: YfType.small.copyWith(color: context.yf.ink),
              ),
            ],
          ),
        ),
      ),
    );
    return YfCard(
      padding: const EdgeInsets.all(YfSpace.s),
      child: Row(
        children: [
          if (failed)
            act(Ph.arrowClockwise, 'Try again', () {
              for (final i in items.where((i) => i.state == ItemState.failed)) {
                d.resume(i.id);
              }
              onDone();
            }),
          act(Ph.shareNetwork, 'Share', () => shareItems(context, items)),
          if (canChooseFolder)
            act(Ph.folder, 'Move', () async {
              await moveItems(context, items);
              onDone();
            }),
          act(Ph.linkSimple, 'Copy links', () {
            final links = {
              for (final i in items)
                if (i.sourceUrl.isNotEmpty) i.sourceUrl,
            };
            Clipboard.setData(ClipboardData(text: links.join('\n')));
            showYfToast(context, '${count(links.length, 'link')} copied');
            onDone();
          }),
          act(Ph.x, 'Take off', () {
            takeOff(context, items, 'The files stay');
            onDone();
          }),
          act(Ph.trash, 'Delete', onDelete),
        ],
      ),
    );
  }
}

/// Everything ever downloaded, also after the file is gone.
class HistoryPage extends StatefulWidget {
  const HistoryPage({super.key});

  @override
  State<HistoryPage> createState() => _HistoryPageState();
}

class _HistoryPageState extends State<HistoryPage> {
  String _find = '';

  Future<void> _clear() async {
    final yes = await showYfSheet<bool>(
      context,
      builder: (context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: YfSpace.m,
        children: [
          Text(
            'Clear the history?',
            style: YfType.heading.copyWith(color: context.yf.ink),
          ),
          Text(
            'Your files stay. yfdm forgets what it already downloaded, so it can no longer skip those.',
            style: YfType.body.copyWith(color: context.yf.inkSoft),
          ),
          YfQuietButton(
            label: 'Clear',
            icon: Ph.trash,
            danger: true,
            onTap: () => Navigator.of(context).pop(true),
          ),
          YfQuietButton(
            label: 'Keep',
            onTap: () => Navigator.of(context).pop(false),
          ),
        ],
      ),
    );
    if ((yes ?? false) && mounted) context.core.history.clear();
  }

  @override
  Widget build(BuildContext context) {
    final core = context.core;
    return ListenableBuilder(
      listenable: core.history,
      builder: (context, _) {
        final c = context.yf;
        final all = core.history.entries;
        final shown = _find.isEmpty
            ? all
            : all
                  .where(
                    (e) => '${e.title} ${e.site}'.toLowerCase().contains(_find),
                  )
                  .toList();
        final now = DateTime.now();
        final month = all
            .where((e) => e.at.year == now.year && e.at.month == now.month)
            .fold<int>(0, (s, e) => s + e.size);
        final free = core.engine.freeSpace(
          core.settings.dir ?? core.downloads.usualDir,
        );
        String or0(int n) => n == 0 ? '0 B' : fmt.bytes(n);
        return YfPage(
          title: 'History',
          maxWidth: context.yfWide ? 760 : YfSize.pageMax,
          actions: [
            if (all.isNotEmpty)
              YfIconButton(
                icon: Ph.trash,
                label: 'Clear history',
                color: c.surface,
                onTap: _clear,
              ),
          ],
          itemCount: shown.length,
          itemGap: 0,
          itemBuilder: (context, n) {
            final e = shown[n];
            return YfPress(
              radius: YfRadii.quiet,
              onTap: e.url.isEmpty ? null : () => openLink(context, e.url),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 9),
                child: Row(
                  spacing: YfSpace.m,
                  children: [
                    Artwork(
                      url: e.thumbnail,
                      icon: iconFor(e.kind),
                      size: 42,
                      radius: YfRadii.pill,
                    ),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        spacing: 2,
                        children: [
                          Text(
                            e.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: YfType.strong.copyWith(color: c.ink),
                          ),
                          Text(
                            [
                              ago(e.at, now),
                              ?e.site,
                              fmt.bytes(e.size),
                            ].where((s) => s.isNotEmpty).join(', '),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: YfType.caption.copyWith(color: c.inkSoft),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
          children: [
            Row(
              spacing: YfSpace.cards,
              children: [
                for (final (label, value) in [
                  ('Library', or0(core.downloads.libraryBytes)),
                  ('This month', or0(month)),
                  if (free != null) ('Free', or0(free)),
                ])
                  Expanded(
                    child: YfCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        spacing: 3,
                        children: [
                          FittedBox(
                            child: Text(
                              value,
                              style: YfType.number.copyWith(color: c.ink),
                            ),
                          ),
                          Text(
                            label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: YfType.caption.copyWith(color: c.inkSoft),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
            YfCard.rows([
              YfRow(
                icon: Ph.broom,
                title: 'Tidy up the library',
                detail: 'Takes off what was moved or deleted outside yfdm',
                onTap: () async {
                  final gone = await core.downloads.tidy();
                  if (!context.mounted) return;
                  gone.isEmpty
                      ? showYfToast(context, 'Every file is where it should be')
                      : showYfToast(
                          context,
                          '${count(gone.length, 'item')} taken off',
                          action: 'Undo',
                          onAction: () => core.downloads.putBack(gone),
                        );
                },
              ),
              if (all.isNotEmpty)
                YfRow(
                  icon: Ph.export,
                  title: 'Save all links',
                  detail: 'As a text file, one on each line',
                  onTap: () async {
                    final ok = await exportText(
                      context,
                      'yfdm-links.txt',
                      '${{for (final e in all)
                        if (e.url.isNotEmpty) e.url}.join('\n')}\n',
                    );
                    if (ok && context.mounted) {
                      showYfToast(context, 'Links saved');
                    }
                  },
                ),
            ]),
            if (all.isEmpty)
              const YfEmpty(
                icon: Ph.clockCounterClockwise,
                title: 'No downloads yet',
                detail: 'yfdm remembers what you downloaded, so it can skip it next time.',
              )
            else
              YfField(
                hint: 'Find in the history',
                icon: Ph.magnifyingGlass,
                onPage: true,
                onChanged: (v) =>
                    setState(() => _find = v.trim().toLowerCase()),
              ),
          ],
        );
      },
    );
  }
}
