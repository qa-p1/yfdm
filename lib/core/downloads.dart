/// The download list: decides what runs when, keeps it going through lost
/// connections and restarts, and hands fetched parts to the finisher.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import 'engine.dart';
import 'extractor.dart';
import 'finish.dart';
import 'history.dart';
import 'media_tool.dart';
import 'models.dart';
import 'naming.dart';
import 'options.dart';
import 'recipe.dart';
import 'resolver.dart';
import 'settings.dart';
import 'sponsors.dart';
import 'store.dart';

enum ItemState { queued, preparing, running, finishing, paused, done, failed }

/// Why waiting downloads are not starting.
enum Hold { paused, offline, wifi, schedule }

/// What is known about the thing being downloaded, for its name and tags.
class About {
  const About({
    this.id,
    this.site,
    this.uploader,
    this.artist,
    this.track,
    this.album,
    this.date,
    this.duration,
    this.chapters = const [],
    this.playlist,
    this.number,
    this.count,
  });
  final String? id;
  final String? site;
  final String? uploader;
  final String? artist;
  final String? track;
  final String? album;
  final String? date;
  final double? duration;
  final List<Chapter> chapters;
  final String? playlist;
  final int? number;
  final int? count;

  /// The same place in a playlist, with what [r] says about the item.
  About fill(LinkResult r) => About(
    id: r.id ?? id,
    site: r.site ?? site,
    uploader: r.uploader ?? uploader,
    artist: r.artist ?? artist,
    track: r.track ?? track,
    album: r.album ?? album,
    date: r.date ?? date,
    duration: r.duration ?? duration,
    chapters: r.chapters.isEmpty ? chapters : r.chapters,
    playlist: playlist,
    number: number,
    count: count,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'site': site,
    'uploader': uploader,
    'artist': artist,
    'track': track,
    'album': album,
    'date': date,
    'duration': duration,
    'chapters': chapters.map((c) => c.toJson()).toList(),
    'playlist': playlist,
    'number': number,
    'count': count,
  }..removeWhere((_, v) => v == null || v is List && v.isEmpty);

  factory About.fromJson(Map<String, Object?> j) => About(
    id: j['id'] as String?,
    site: j['site'] as String?,
    uploader: j['uploader'] as String?,
    artist: j['artist'] as String?,
    track: j['track'] as String?,
    album: j['album'] as String?,
    date: j['date'] as String?,
    duration: (j['duration'] as num?)?.toDouble(),
    chapters: [
      for (final c in (j['chapters'] as List? ?? []).cast<Map>())
        Chapter.fromJson(c.cast()),
    ],
    playlist: j['playlist'] as String?,
    number: (j['number'] as num?)?.toInt(),
    count: (j['count'] as num?)?.toInt(),
  );
}

/// Says that numbers moved, many times a second when much is going on. Kept
/// apart from the list itself, so that a percentage does not redraw a screen.
class Ticker extends ChangeNotifier {
  void tick() => notifyListeners();
}

class DownloadItem {
  DownloadItem({
    required this.id,
    required this.title,
    required this.sourceUrl,
    required this.kind,
    required this.label,
    required this.dir,
    this.detail = '',
    this.choiceKey,
    this.plan,
    this.thumbnail,
    this.about = const About(),
    this.recipe = const Recipe(),
    this.name,
    this.state = ItemState.queued,
    this.done = 0,
    this.total = 0,
    this.path,
    this.files = const [],
    this.errorKind,
    this.errorText,
    this.order = 0,
    this.speedLimit = 0,
    DateTime? created,
    this.finished,
  }) : created = created ?? DateTime.now();

  final String id;
  String title;
  final String sourceUrl;
  ChoiceKind kind;
  String label;
  String detail;
  String dir;
  String? choiceKey;
  Plan? plan;
  String? thumbnail;
  About about;
  Recipe recipe;

  /// A name the user typed, instead of the pattern.
  String? name;
  ItemState state;
  int done;
  int total;
  double speed = 0;

  /// The speeds of the last minute, newest last.
  final List<double> speeds = [];

  /// Moves with [done], [total] and [speed].
  final progress = Ticker();

  /// The file, or the folder when one download became many files.
  String? path;

  /// Every file it made.
  List<String> files;
  String? errorKind;

  /// What went wrong in the words of the site or system, for "copy details".
  String? errorText;

  /// Lower runs first.
  double order;
  int speedLimit;
  final DateTime created;
  DateTime? finished;

  /// Starts now, whatever the queue, the schedule or Wi-Fi say.
  bool force = false;

  int _tries = 0;
  int _refreshes = 0;
  int _mark = 0;
  DateTime? _notBefore;

  /// Goes up whenever the work is stopped, so late answers are ignored.
  int _run = 0;
  Stopper? _stopper;

  /// What an earlier look at the link said is no good any more.
  bool _stale = false;

  late final String _link = sameLink(sourceUrl);

  /// The JSON of a finished download, which rarely changes again.
  String? _json;
  String _encoded() => state == ItemState.done
      ? _json ??= jsonEncode(toJson())
      : jsonEncode(toJson());

  DateTime _sampled = DateTime(0);

  void _moved(int done, int total, double speed) {
    this
      ..done = done
      ..total = total
      ..speed = speed;
    final now = DateTime.now();
    if (now.difference(_sampled) >= const Duration(milliseconds: 500)) {
      _sampled = now;
      speeds.add(speed);
      if (speeds.length > 120) speeds.removeAt(0);
    }
    progress.tick();
  }

  double? get fraction => total > 0 ? (done / total).clamp(0, 1) : null;
  bool get isActive =>
      state != ItemState.paused &&
      state != ItemState.done &&
      state != ItemState.failed;
  bool get isWorking => isActive && state != ItemState.queued;

  /// Waiting to try again after a lost connection.
  bool get isRetrying => state == ItemState.queued && _notBefore != null;
  bool get isMedia =>
      kind == ChoiceKind.video ||
      kind == ChoiceKind.videoOnly ||
      kind == ChoiceKind.audio;
  bool get isLive => switch (plan) {
    EnginePlan(:final parts) => parts.any((x) => x.live),
    _ => false,
  };
  String? get site => about.site;

  Map<String, Object?> toJson() => {
    'id': id,
    'title': title,
    'source': sourceUrl,
    'kind': kind.name,
    'label': label,
    'detail': detail,
    'dir': dir,
    'choice': choiceKey,
    'plan': state == ItemState.done ? null : plan?.toJson(),
    'thumb': thumbnail,
    'about': about.toJson(),
    'recipe': recipe.toJson(),
    'name': name,
    'state': state.name,
    'done': done,
    'total': total,
    'path': path,
    'files': files,
    'error': errorKind,
    'errorText': errorText,
    'order': order,
    'limit': speedLimit,
    'created': created.toIso8601String(),
    'finished': finished?.toIso8601String(),
  };

  factory DownloadItem.fromJson(Map<String, Object?> j) {
    final about = (j['about'] as Map?)?.cast<String, Object?>();
    final path = j['path'] as String?;
    return DownloadItem(
      id: j['id'] as String,
      title: j['title'] as String? ?? 'Download',
      sourceUrl: j['source'] as String? ?? '',
      kind: ChoiceKind.values.asNameMap()[j['kind']] ?? ChoiceKind.file,
      label: j['label'] as String? ?? '',
      detail: j['detail'] as String? ?? '',
      dir: j['dir'] as String? ?? '',
      choiceKey: j['choice'] as String?,
      plan: j['plan'] == null ? null : Plan.fromJson((j['plan'] as Map).cast()),
      thumbnail: j['thumb'] as String?,
      // The first version only kept the site.
      about: about == null
          ? About(site: j['site'] as String?)
          : About.fromJson(about),
      recipe: j['recipe'] == null
          ? const Recipe()
          : Recipe.fromJson((j['recipe'] as Map).cast()),
      name: j['name'] as String?,
      state: ItemState.values.asNameMap()[j['state']] ?? ItemState.queued,
      done: (j['done'] as num?)?.toInt() ?? 0,
      total: (j['total'] as num?)?.toInt() ?? 0,
      path: path,
      files: (j['files'] as List?)?.cast<String>() ?? [?path],
      errorKind: j['error'] as String?,
      errorText: j['errorText'] as String?,
      order: (j['order'] as num?)?.toDouble() ?? 0,
      speedLimit: (j['limit'] as num?)?.toInt() ?? 0,
      created: DateTime.tryParse(j['created'] as String? ?? ''),
      finished: DateTime.tryParse(j['finished'] as String? ?? ''),
    );
  }
}

/// Fetches formats the engine can't, through the extractor.
typedef ExtractorFetch = Future<List<String>> Function({
  required String jobId,
  required String url,
  required List<String> formats,
  required String dir,
  required int connections,
  required int speedLimit,
  required void Function(int done, int total, double speed) onProgress,
});

class Downloads extends ChangeNotifier {
  Downloads({
    required this.settings,
    required this.history,
    required this.engine,
    required File storeFile,
    required this.usualDir,
    required this.workDir,
    MediaTool? tool,
    Resolver? resolver,
    ExtractorFetch? fetch,
    void Function(String id)? stopFetch,
    this.sameHome,
  }) : _store = JsonFile(storeFile),
       finisher = Finisher(tool ?? BuiltInTool()),
       resolver = resolver ?? Resolver(engine: engine),
       _fetch = fetch ?? Extractor.instance.download,
       _stopFetch = stopFetch ?? Extractor.instance.cancelDownload {
    settings.addListener(_onSettings);
  }

  final Settings settings;
  final History history;
  final Engine engine;
  final Finisher finisher;
  final Resolver resolver;
  final JsonFile _store;
  final ExtractorFetch _fetch;
  final void Function(String id) _stopFetch;

  /// Where files go unless the user chose a folder.
  final String usualDir;

  /// The app's own folder for unfinished files.
  final String workDir;

  /// iPhones move the app's folder with every update: this turns a stored
  /// path into where it is now.
  final String Function(String path)? sameHome;

  void Function(DownloadItem)? onDone;
  void Function(DownloadItem)? onFailed;

  /// Newest first.
  final List<DownloadItem> items = [];

  /// Moves when any download gets further. Listeners of the list itself hear
  /// only when something starts, ends or changes place.
  final progress = Ticker();
  final _byId = <String, DownloadItem>{};
  Set<String>? _known;

  /// Links that are looked at before their turn, so that the next download
  /// starts the moment there is room for it.
  final _ahead = <String, ({Future<LinkResult?> result, DateTime at})>{};
  bool _looking = false;
  Timer? _again;
  Hold? _lastHold;
  (int, String)? _configured;
  StreamSubscription<JobEvent>? _sub;
  Timer? _timer;
  int _seq = 0;
  bool _online = true;
  bool _metered = false;

  /// Jobs the engine still has, and those it was told to stop.
  final _inEngine = <String>{};
  final _stopping = <String>{};

  /// Ways to hear from jobs that are not the item's own (subtitles, cover).
  final _side = <String, Completer<String?>>{};

  Future<void> load() async {
    final j = await _store.read();
    if (j is List) {
      for (final e in j) {
        try {
          items.add(DownloadItem.fromJson((e as Map).cast()));
        } catch (_) {
          // One entry that can't be read must not lose the others.
        }
      }
    }
    final home = sameHome;
    for (final i in items) {
      if (home != null) {
        i
          ..dir = home(i.dir)
          ..path = i.path == null ? null : home(i.path!)
          ..files = i.files.map(home).toList();
      }
      if (i.isActive) {
        i.state = settings.autoResume ? ItemState.queued : ItemState.paused;
      } else if (i.state == ItemState.failed &&
          settings.autoResume &&
          _passing.contains(i.errorKind)) {
        i.state = ItemState.queued;
      }
    }
    _sub = engine.events().listen(_onEvent);
    _configure();
    _timer = Timer.periodic(const Duration(seconds: 15), (_) {
      // The scheduled hours may have begun or ended.
      _configure();
      _pump(changed: false);
      // How far things are is only worth writing down now and then.
      if (items.any((i) => i.isWorking)) _save();
    });
    _pump();
  }

  @override
  void dispose() {
    settings.removeListener(_onSettings);
    _sub?.cancel();
    _timer?.cancel();
    _again?.cancel();
    progress.dispose();
    super.dispose();
  }

  Future<void> flush() => _store.flush();

  void _changed({bool save = true}) {
    _known = null;
    if (save) _save();
    notifyListeners();
  }

  void _save() =>
      _store.writeText(() => '[${items.map((i) => i._encoded()).join(',')}]');

  void setThumbnail(DownloadItem i, String url) {
    i
      ..thumbnail = url
      .._json = null;
    _changed();
  }

  DownloadItem? byId(String id) {
    final i = _byId[id];
    if (i != null) return i;
    for (final i in items) {
      if (i.id == id) return _byId[id] = i;
    }
    return null;
  }

  // ---- adding -------------------------------------------------------------

  String _newId() =>
      '${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}${(_seq++).toRadixString(36)}';

  double _last() => items.fold(0.0, (m, i) => i.order > m ? i.order : m) + 1;

  String folderFor(ChoiceKind kind, {String? playlist}) {
    final base = settings.dirFor(kind) ?? settings.dir ?? usualDir;
    return playlist == null || !settings.listFolders
        ? base
        : p.join(base, engine.safeStem(playlist));
  }

  /// Already on the list or downloaded before.
  bool isKnown(String url, ChoiceKind kind) =>
      history.has(url, kind) ||
      (_known ??= {
        for (final i in items)
          if (i.state != ItemState.failed)
            '${i.kind == ChoiceKind.audio} ${i._link}',
      }).contains('${kind == ChoiceKind.audio} ${sameLink(url)}');

  /// Start downloading `choice` from `result`.
  DownloadItem add(
    LinkResult result,
    Choice choice, {
    Recipe? recipe,
    String? name,
    String? dir,
  }) {
    final r = recipe ?? settings.recipe;
    final named =
        choice.kind == ChoiceKind.file ||
        choice.kind == ChoiceKind.image ||
        choice.kind == ChoiceKind.page;
    final item = DownloadItem(
      id: _newId(),
      title: named
          ? choice.name ?? choice.label
          : result.title ?? hostLabel(result.url),
      sourceUrl: result.url,
      kind: choice.kind,
      label: choice.label,
      detail: choice.detail,
      dir: dir ?? folderFor(choice.kind),
      choiceKey: choice.key,
      plan: withExtras(choice, result, r),
      thumbnail: choice.kind == ChoiceKind.image
          ? choice.url
          : result.thumbnail,
      about: const About().fill(result),
      recipe: r,
      name: name,
      total: choice.size ?? 0,
      order: _last(),
    );
    items.insert(0, item);
    _pump();
    return item;
  }

  /// Queue links that are looked at one by one when their turn comes.
  /// Returns how many were added; known ones are left out if asked.
  int addLinks(
    List<PlaylistEntry> entries, {
    ChoiceKind? kind,
    String? key,
    Recipe? recipe,
    String? playlist,
    String? site,
    bool skipKnown = false,

    /// Position in the whole list for each entry, for numbered names.
    List<int>? numbers,
    int? count,
  }) {
    final k = kind ?? settings.defaultKind;
    final c = key ?? settings.defaultKey;
    var order = _last();
    final added = <DownloadItem>[];
    for (var n = 0; n < entries.length; n++) {
      final e = entries[n];
      if (skipKnown && isKnown(e.url, k)) continue;
      added.add(
        DownloadItem(
          id: _newId(),
          title: e.title.isEmpty ? hostLabel(e.url) : e.title,
          sourceUrl: e.url,
          kind: k,
          label: labelForKey(c),
          dir: folderFor(k, playlist: playlist),
          thumbnail: e.thumbnail,
          about: About(
            site: site,
            uploader: e.uploader,
            duration: e.duration,
            playlist: playlist,
            number: numbers?[n],
            count: count,
          ),
          recipe: recipe ?? settings.recipe,
          choiceKey: c,
          order: order++,
        ),
      );
    }
    items.insertAll(0, added.reversed);
    _pump();
    return added.length;
  }

  /// Convert, cut or take the sound out of files already here.
  void convert(List<String> paths, ChoiceKind kind, Recipe recipe) {
    var order = _last();
    for (final path in paths) {
      final title = p.basenameWithoutExtension(path);
      items.insert(
        0,
        DownloadItem(
          id: _newId(),
          title: title,
          sourceUrl: '',
          kind: kind,
          label: kind == ChoiceKind.audio
              ? recipe.sound.label
              : recipe.box.name.toUpperCase(),
          dir: folderFor(kind),
          plan: LocalPlan(path: path, ext: p.extension(path)),
          recipe: recipe,
          name: title,
          order: order++,
        ),
      );
    }
    _pump();
  }

  // ---- the queue ----------------------------------------------------------

  void setNetwork({required bool online, required bool metered}) {
    if (online == _online && metered == _metered) return;
    final back = online && !_online;
    _online = online;
    _metered = metered;
    if (back) {
      for (final i in items) {
        i
          .._notBefore = null
          .._tries = 0;
      }
    }
    _pump();
  }

  Hold? get hold {
    if (settings.queuePaused) return Hold.paused;
    if (!_online) return Hold.offline;
    if (settings.wifiOnly && _metered) return Hold.wifi;
    if (settings.scheduleLimit == 0 && !settings.inSchedule(DateTime.now())) {
      return Hold.schedule;
    }
    return null;
  }

  bool _held(DownloadItem i) =>
      i.plan is! LocalPlan && (i.force ? !_online : hold != null);

  /// Starts what may run and holds back what may not. [changed] says that the
  /// caller changed something that has to be shown and saved.
  void _pump({bool changed = true}) {
    final now = DateTime.now();
    final held = hold;
    if (held != _lastHold) changed = true;
    _lastHold = held;
    for (final i in items) {
      final fetching =
          i.state == ItemState.running || i.state == ItemState.preparing;
      if (fetching && _held(i)) {
        _halt(i);
        i.state = ItemState.queued;
        changed = true;
      }
    }
    var busy = items.where((i) => i.isWorking).length;
    final waiting = items.where((i) => i.state == ItemState.queued).toList()
      ..sort((a, b) {
        if (a.force != b.force) return a.force ? -1 : 1;
        return a.order.compareTo(b.order);
      });
    DateTime? next;
    for (final i in waiting) {
      if (!i.force && busy >= settings.atOnce) continue;
      if (_held(i) || _stopping.contains(i.id)) continue;
      final at = i._notBefore;
      if (at != null && at.isAfter(now)) {
        if (next == null || at.isBefore(next)) next = at;
        continue;
      }
      busy++;
      changed = true;
      unawaited(_launch(i));
    }
    _again?.cancel();
    _again = next == null
        ? null
        : Timer(
            next.difference(now) + const Duration(milliseconds: 50),
            () => _pump(changed: false),
          );
    _lookAhead();
    if (changed) _changed();
  }

  /// Gets one of the next two links ready while others download. Never while
  /// a link that is up now is still being looked at: that one comes first.
  void _lookAhead() {
    if (_looking || items.any((i) => i.state == ItemState.preparing)) return;
    final next =
        items
            .where((i) => i.state == ItemState.queued && i._notBefore == null)
            .toList()
          ..sort((a, b) => a.order.compareTo(b.order));
    final i = next
        .where((i) => !_held(i))
        .take(2)
        .where((i) => i.plan == null && !i._stale && !_ahead.containsKey(i.id))
        .firstOrNull;
    if (i == null) return;
    _looking = true;
    _ahead[i.id] = (
      result: resolver
          .resolve(i.sourceUrl, limit: 10000)
          .then<LinkResult?>((r) => r, onError: (_) => null)
          .whenComplete(() {
            _looking = false;
            _lookAhead();
          }),
      at: DateTime.now(),
    );
  }

  Future<LinkResult> _look(DownloadItem i) async {
    final early = _ahead.remove(i.id);
    // Media addresses live for hours. This stays well inside that.
    if (early != null &&
        !i._stale &&
        DateTime.now().difference(early.at) < const Duration(minutes: 30)) {
      final r = await early.result;
      if (r != null && r.kind != LinkKind.problem) return r;
    }
    final stale = i._stale;
    i._stale = false;
    // A list that waited in the queue comes in whole.
    return resolver.resolve(i.sourceUrl, limit: 10000, fresh: stale);
  }

  /// Tells the engine about limits and proxy, when they are new.
  void _configure() {
    final now = (settings.limitAt(DateTime.now()), settings.proxy);
    if (now == _configured) return;
    _configured = now;
    engine.configure(speedLimit: now.$1, proxy: now.$2);
  }

  void _onSettings() {
    _configure();
    _pump(changed: false);
  }

  /// Stop the work without saying what state comes next.
  void _halt(DownloadItem i) {
    i
      .._run += 1
      ..speed = 0;
    i._stopper?.stop();
    i._stopper = null;
    for (final id in [i.id, _sideId(i)]) {
      if (_inEngine.contains(id) && _stopping.add(id)) engine.pause(id);
    }
    if (i.plan is YtdlpPlan) _stopFetch(i.id);
  }

  static String _sideId(DownloadItem i) => '${i.id}-x';

  Future<void> _launch(DownloadItem i) async {
    final run = ++i._run;
    bool gone() => i._run != run;
    i
      ..state = ItemState.preparing
      ..errorKind = null
      ..errorText = null
      .._notBefore = null;
    _changed();
    try {
      if (i.plan == null) {
        final r = await _look(i);
        if (gone()) return;
        if (!_take(i, r)) return;
      }
      await Directory(i.dir).create(recursive: true);
      if (gone()) return;
      _checkSpace(i);
      switch (i.plan!) {
        case final EnginePlan plan:
          i.state = ItemState.running;
          _inEngine.add(i.id);
          engine.start(
            id: i.id,
            dir: i.dir,
            stem: engine.safeStem(stemFor(i)),
            ext: plan.ext,
            parts: plan.parts,
            keepParts: i.isMedia,
            connections: settings.connections,
            speedLimit: i.speedLimit,
          );
          _changed();
          _lookAhead();
        case final YtdlpPlan plan:
          await _runExtractor(i, plan, gone);
        case final LocalPlan plan:
          if (!File(plan.path).existsSync()) {
            throw const _Failed('missing', 'The file is no longer there');
          }
          await _finish(i, [Piece(plan.path, PartRole.main)], gone);
        case final PagePlan plan:
          i.state = ItemState.running;
          _changed();
          final (path, missed) = await engine.savePage(
            plan.url,
            i.dir,
            stemFor(i),
          );
          if (gone()) return;
          if (missed > 0) i.detail = '$missed pictures could not be saved';
          _complete(i, [path]);
      }
    } catch (e) {
      if (!gone()) _fail(i, e);
    }
  }

  void _checkSpace(DownloadItem i) {
    if (i.total <= 0) return;
    // Parts and the finished file exist side by side for a moment.
    final need = (i.total - i.done) + (i.isMedia ? i.total : 0);
    final free = engine.freeSpace(i.dir);
    if (free != null && free < need + (50 << 20)) {
      throw _Failed('disk', '$need bytes needed, $free free in ${i.dir}');
    }
  }

  /// Fill in an item from what its link turned out to be. False when the item
  /// itself is gone, because the link was a whole list.
  bool _take(DownloadItem i, LinkResult r) {
    // Fresh addresses were refused as well: another way to the same video.
    if (i._refreshes > 1) r = r.formats?.streams() ?? r;
    if (r.kind == LinkKind.playlist && r.entries.isNotEmpty) {
      _drop(i);
      addLinks(
        r.entries,
        kind: i.kind,
        key: i.choiceKey,
        recipe: i.recipe,
        playlist: r.title,
        site: r.site,
        numbers: [for (var n = 1; n <= r.entries.length; n++) n],
        count: r.entries.length,
      );
      return false;
    }
    final c =
        choiceByKey(
          r,
          i.choiceKey,
          i.kind,
          open: i.recipe.box == VideoBox.webm,
        ) ??
        (r.kind == LinkKind.file ? r.files.firstOrNull : null) ??
        r.video.firstOrNull ??
        r.audio.firstOrNull;
    if (c == null) {
      throw _Failed(r.issue?.name ?? 'nothingFound', r.detail ?? '');
    }
    final fresh = i.label.isEmpty || i.detail.isEmpty;
    i
      ..kind = c.kind
      ..choiceKey = c.kind == ChoiceKind.file ? 'file' : i.choiceKey ?? c.key
      ..plan = withExtras(c, r, i.recipe)
      ..thumbnail ??= r.thumbnail
      ..about = i.about.fill(r);
    if (fresh) {
      i
        ..label = c.label
        ..detail = c.detail;
    }
    if (r.title != null) i.title = c.name ?? r.title!;
    if (c.size != null) i.total = c.size!;
    return true;
  }

  Future<void> _runExtractor(
    DownloadItem i,
    YtdlpPlan plan,
    bool Function() gone,
  ) async {
    i.state = ItemState.running;
    _changed();
    final dir = Directory(p.join(workDir, i.id))..createSync(recursive: true);
    final side = _fetchExtras(i, plan.extras);
    final paths = await _fetch(
      jobId: i.id,
      url: plan.pageUrl,
      formats: plan.formats,
      dir: dir.path,
      connections: settings.connections,
      speedLimit: i.speedLimit > 0
          ? i.speedLimit
          : settings.limitAt(DateTime.now()),
      onProgress: (done, total, speed) {
        if (gone()) return;
        i._moved(done, total > 0 ? total : i.total, speed);
        progress.tick();
      },
    );
    final extras = await side;
    if (gone()) return;
    await _finish(i, [
      for (var n = 0; n < paths.length; n++)
        Piece(
          paths[n],
          paths.length == 1
              ? PartRole.main
              : n == 0
              ? PartRole.video
              : PartRole.audio,
        ),
      ...extras,
    ], gone);
  }

  Future<List<Piece>> _fetchExtras(DownloadItem i, List<PartData> parts) async {
    if (parts.isEmpty) return const [];
    final id = _sideId(i);
    final done = _side[id] = Completer<String?>();
    _inEngine.add(id);
    engine.start(
      id: id,
      dir: i.dir,
      stem: 'extras',
      ext: 'bin',
      parts: parts,
      keepParts: true,
      connections: 1,
      speedLimit: 0,
    );
    final dir = await done.future.timeout(
      const Duration(minutes: 1),
      onTimeout: () => null,
    );
    _side.remove(id);
    return dir == null ? const [] : _pieces(dir, parts);
  }

  List<Piece> _pieces(String dir, List<PartData> parts) => [
    for (var n = 0; n < parts.length; n++)
      if (!parts[n].optional || File(p.join(dir, 'part$n')).existsSync())
        Piece(p.join(dir, 'part$n'), parts[n].role, lang: parts[n].lang),
  ];

  void _onEvent(JobEvent e) {
    final ended = switch (e.state) {
      JobState.done ||
      JobState.paused ||
      JobState.failed ||
      JobState.cancelled => true,
      _ => false,
    };
    if (ended) {
      _inEngine.remove(e.id);
      if (_stopping.remove(e.id)) scheduleMicrotask(_pump);
    }
    final side = _side[e.id];
    if (side != null) {
      if (ended && !side.isCompleted) side.complete(e.path);
      return;
    }
    final i = byId(e.id);
    if (i == null || i.state != ItemState.running) return;
    switch (e.state) {
      case JobState.running:
        i._moved(
          e.done.toInt(),
          e.total > BigInt.zero ? e.total.toInt() : i.total,
          e.speed.toDouble(),
        );
        // Real progress earns a fresh set of tries.
        if (i.done > i._mark + (1 << 20)) {
          i
            .._mark = i.done
            .._tries = 0;
        }
        progress.tick();
      case JobState.done:
        final plan = i.plan;
        if (!i.isMedia || plan is! EnginePlan) {
          _complete(i, [e.path!]);
          return;
        }
        i.done = i.total = e.done.toInt();
        final run = i._run;
        _finish(
          i,
          _pieces(e.path!, plan.parts),
          () => i._run != run,
        ).catchError((Object x) {
          if (i._run == run) _fail(i, x);
        });
      case JobState.failed:
        _fail(i, _Failed(e.errorKind ?? 'network', e.error ?? ''));
      case JobState.paused || JobState.cancelled:
        i.state = ItemState.paused;
        _changed();
      case JobState.queued || JobState.merging:
        break;
    }
  }

  // ---- finishing ----------------------------------------------------------

  String stemFor(DownloadItem i) {
    if (i.name != null) return i.name!;
    if (!i.isMedia) return i.title;
    final a = i.about;
    final base = fillName(
      a.playlist != null && a.number != null
          ? settings.listFileName
          : settings.fileName,
      NameParts(
        title: i.title,
        uploader: a.uploader == null ? null : cleanUploader(a.uploader!),
        artist: a.artist,
        site: a.site,
        date: a.date,
        quality: i.label,
        playlist: a.playlist,
        number: a.number,
        count: a.count,
        id: a.id,
      ),
    );
    return i.kind == ChoiceKind.videoOnly ? '$base (video only)' : base;
  }

  Tags _tagsFor(DownloadItem i) {
    final a = i.about;
    return Tags(
      title: a.track ?? i.title,
      artist:
          a.artist ?? (a.uploader == null ? null : cleanUploader(a.uploader!)),
      album: a.album ?? (i.kind == ChoiceKind.audio ? a.playlist : null),
      date: a.date,
      source: i.sourceUrl,
      track: a.playlist == null ? null : a.number,
      tracks: a.playlist == null ? null : a.count,
    );
  }

  Future<void> _finish(
    DownloadItem i,
    List<Piece> pieces,
    bool Function() gone,
  ) async {
    i
      ..state = ItemState.finishing
      ..speed = 0;
    _changed();
    // Next to its final place, so the last step is a quick rename.
    final work = Directory(p.join(i.dir, '.yfdm-${i.id}'));
    if (work.existsSync()) work.deleteSync(recursive: true);
    work.createSync(recursive: true);
    if (Platform.isAndroid) File(p.join(work.path, '.nomedia')).createSync();
    final stopper = i._stopper = Stopper();
    try {
      final id = i.about.id;
      final cuts =
          i.recipe.skipSponsors &&
              id != null &&
              i.about.site == 'YouTube' &&
              i.plan is! LocalPlan
          ? await sponsorSpans(engine, id, settings.skipKinds)
          : const <Span>[];
      List<Finished> made;
      try {
        made = await finisher.run(
          FinishJob(
            pieces: pieces,
            recipe: i.recipe,
            work: work.path,
            kind: i.kind,
            tags: i.plan is LocalPlan ? const Tags() : _tagsFor(i),
            chapters: i.about.chapters,
            cuts: cuts,
          ),
          onProgress: (f) {
            if (gone()) return;
            i
              ..done = (f * 1000).round()
              ..total = 1000
              ..progress.tick();
            progress.tick();
          },
          stopper: stopper,
        );
      } on ToolError catch (e) {
        final alone = pieces
            .where(
              (x) => x.role != PartRole.subtitle && x.role != PartRole.cover,
            )
            .toList();
        if (e.cancelled || alone.length > 1 || i.plan is LocalPlan) rethrow;
        // Something ffmpeg doesn't know: the file as the site sent it.
        final copy = p.join(work.path, 'original');
        await File(alone.first.path).copy(copy);
        made = [Finished(copy, null, i.plan!.ext)];
      }
      if (gone()) return;
      final files = <String>[];
      final stem = stemFor(i);
      String? folder;
      for (final f in made) {
        final name = f.name;
        final String to;
        if (name == null) {
          to = engine.freePath(i.dir, stem, f.ext);
        } else if (name.startsWith('.')) {
          final main = files.isEmpty
              ? stem
              : p.basenameWithoutExtension(files.first);
          to = engine.freePath(folder ?? i.dir, '$main$name', f.ext);
        } else {
          folder ??= engine.freePath(i.dir, stem, '');
          Directory(folder).createSync(recursive: true);
          to = engine.freePath(folder, name, f.ext);
        }
        files.add((await File(f.path).rename(to)).path);
      }
      _complete(i, files, folder: folder);
    } finally {
      i._stopper = null;
      try {
        if (work.existsSync()) work.deleteSync(recursive: true);
      } on FileSystemException {
        // Something still has it open; it is only leftovers.
      }
    }
  }

  void _complete(DownloadItem i, List<String> files, {String? folder}) {
    var size = 0;
    for (final f in files) {
      try {
        size += File(f).lengthSync();
      } on FileSystemException {
        // Moved away in the meantime.
      }
    }
    i
      ..state = ItemState.done
      ..files = files
      ..path = folder ?? files.first
      ..done = size
      ..total = size
      ..speed = 0
      ..speeds.clear()
      ..force = false
      ..finished = DateTime.now()
      .._json = null;
    if (i.plan is! LocalPlan) {
      history.add(
        HistoryEntry(
          url: i.sourceUrl,
          title: i.title,
          kind: i.kind,
          at: i.finished!,
          site: i.site,
          thumbnail: i.thumbnail,
          size: size,
          key: i.choiceKey,
        ),
      );
    }
    _clearParts(i);
    onDone?.call(i);
    _pump();
  }

  void _clearParts(DownloadItem i) {
    engine
      ..cancel(i.id)
      ..cancel(_sideId(i));
    for (final d in [
      p.join(workDir, i.id),
      if (i.dir.isNotEmpty) p.join(i.dir, '.yfdm-${i.id}'),
    ]) {
      try {
        Directory(d).deleteSync(recursive: true);
      } on FileSystemException {
        // Usually it was never there.
      }
    }
  }

  // ---- failing and trying again -------------------------------------------

  /// Problems that often pass by themselves.
  static const _passing = {
    'network', 'timeout', 'offline', 'unreachable', 'http', 'busy', //
  };

  void _fail(DownloadItem i, Object error) {
    final (kind, text) = switch (error) {
      _Failed(:final kind, :final text) => (kind, text),
      ExtractorError(:final code, :final message) => (code, message),
      ToolError(:final message) => ('finish', message),
      final FileSystemException e => (
        e.osError?.errorCode == 28 ? 'disk' : 'permission',
        '$e',
      ),
      _ => ('network', '$error'),
    };
    i
      .._run += 1
      ..speed = 0;
    if (kind == 'expired' && i._refreshes < 3 && i.sourceUrl.isNotEmpty) {
      // Media links only live for hours: get fresh ones and carry on.
      i
        .._refreshes += 1
        .._stale = true
        ..plan = null
        ..state = ItemState.queued;
      _pump();
      return;
    }
    final most = kind == 'http' ? 2 : 6;
    if (_passing.contains(kind) && i._tries < most) {
      i
        .._tries += 1
        .._notBefore = DateTime.now().add(
          Duration(seconds: 3 * (1 << i._tries)),
        )
        ..state = ItemState.queued
        ..errorKind = kind
        ..errorText = text;
      _pump();
      return;
    }
    i
      ..state = ItemState.failed
      ..force = false
      ..errorKind = kind
      ..errorText = text;
    onFailed?.call(i);
    _pump();
  }

  // ---- what the user can do -----------------------------------------------

  void pause(String id) {
    final i = byId(id);
    if (i == null || !i.isActive) return;
    _halt(i);
    i
      ..state = ItemState.paused
      ..force = false;
    _pump();
  }

  /// Carry on, or try again after a failure.
  void resume(String id, {bool now = false}) {
    final i = byId(id);
    if (i == null || i.state == ItemState.done) return;
    // A look at the link again finds new addresses and new sign-ins.
    if (i.state == ItemState.failed &&
        i.sourceUrl.isNotEmpty &&
        i.errorKind != 'finish' &&
        i.errorKind != 'disk') {
      i
        ..plan = null
        .._stale = true;
    }
    i
      .._tries = 0
      .._refreshes = 0
      .._notBefore = null
      ..force = now || i.force;
    if (!i.isWorking) i.state = ItemState.queued;
    _pump();
  }

  void pauseAll() => settings.queuePaused = true;

  void resumeAll() {
    for (final i in items) {
      if (i.state == ItemState.paused) i.state = ItemState.queued;
    }
    settings.queuePaused = false;
    _pump();
  }

  void retryFailed() {
    for (final i in items.where((i) => i.state == ItemState.failed).toList()) {
      resume(i.id);
    }
  }

  /// End a live recording and keep what there is.
  void stopRecording(String id) => engine.finish(id);

  void setItemLimit(String id, int bytesPerSecond) {
    byId(id)?.speedLimit = bytesPerSecond;
    engine.setLimit(id, bytesPerSecond);
    _changed();
  }

  List<DownloadItem> get queue =>
      items.where((i) => i.state == ItemState.queued).toList()
        ..sort((a, b) => a.order.compareTo(b.order));

  /// Put a waiting download at this place among the waiting ones.
  void moveInQueue(String id, int to) {
    final q = queue;
    final from = q.indexWhere((i) => i.id == id);
    if (from < 0) return;
    final i = q.removeAt(from);
    q.insert(to.clamp(0, q.length), i);
    // Between its new neighbours; numbers go on forever, so no renumbering.
    final at = q.indexOf(i);
    final before = at == 0 ? null : q[at - 1].order;
    final after = at == q.length - 1 ? null : q[at + 1].order;
    i.order = before == null
        ? (after ?? 0) - 1
        : after == null
        ? before + 1
        : (before + after) / 2;
    _changed();
  }

  void _drop(DownloadItem i) {
    items.remove(i);
    _byId.remove(i.id);
    _ahead.remove(i.id);
  }

  /// Back on the list, after [remove] without deleting the files. What was
  /// still on its way starts from the beginning.
  void putBack(Iterable<DownloadItem> gone) {
    for (final i in gone) {
      if (byId(i.id) != null) continue;
      if (i.state != ItemState.done && i.state != ItemState.failed) {
        i
          ..state = ItemState.queued
          ..done = 0;
      }
      final at = items.indexWhere((x) => x.created.isBefore(i.created));
      items.insert(at < 0 ? items.length : at, i);
    }
    _pump();
  }

  /// Stop and forget. Finished files stay unless [files] is set. Returns what
  /// went, for [putBack].
  List<DownloadItem> remove(Iterable<String> ids, {bool files = false}) {
    final gone = <DownloadItem>[];
    for (final id in ids.toList()) {
      final i = byId(id);
      if (i == null) continue;
      if (i.state != ItemState.done) {
        i
          .._run += 1
          .._stopper?.stop();
        if (i.plan is YtdlpPlan) _stopFetch(i.id);
        for (final x in [i.id, _sideId(i)]) {
          if (_inEngine.contains(x)) _stopping.add(x);
        }
        _clearParts(i);
      } else if (files) {
        for (final f in i.files) {
          try {
            File(f).deleteSync();
          } on FileSystemException {
            // Already gone.
          }
        }
        final dir = i.path;
        if (dir != null &&
            i.files.length > 1 &&
            FileSystemEntity.isDirectorySync(dir)) {
          try {
            // Only when empty: other files in it are not ours.
            Directory(dir).deleteSync();
          } on FileSystemException {
            // Not empty.
          }
        }
      }
      _drop(i);
      gone.add(i);
    }
    _pump();
    return gone;
  }

  /// Takes finished downloads off whose files are no longer there. A drive that
  /// isn't plugged in right now doesn't count.
  Future<List<DownloadItem>> tidy() async {
    final lost = <String>[];
    for (final i in items.toList()) {
      final path = i.path;
      if (i.state != ItemState.done || path == null) continue;
      if (await FileSystemEntity.type(path) == FileSystemEntityType.notFound &&
          !await _driveIsAway(path)) {
        lost.add(i.id);
      }
    }
    return remove(lost);
  }

  /// Give a finished file another name. Returns false when that fails.
  bool rename(String id, String name) {
    final i = byId(id);
    final stem = engine.safeStem(name);
    if (i == null || name.trim().isEmpty) return false;
    if (i.state != ItemState.done) {
      i.name = stem;
      _changed();
      return true;
    }
    try {
      final old = i.path!;
      final dir = p.dirname(old);
      if (FileSystemEntity.isDirectorySync(old)) {
        final to = Directory(old)
            .renameSync(engine.freePath(dir, stem, ''))
            .path;
        i.files = [
          for (final f in i.files) p.join(to, p.relative(f, from: old)),
        ];
        i.path = to;
      } else {
        final was = p.basenameWithoutExtension(old);
        final files = <String>[];
        for (final f in i.files) {
          final rest = p.basename(f).startsWith(was)
              ? p.basename(f).substring(was.length)
              : p.extension(f);
          final to = engine.freePath(
            dir,
            '$stem${p.withoutExtension(rest) == rest ? '' : p.withoutExtension(rest)}',
            p.extension(f),
          );
          files.add(File(f).renameSync(to).path);
        }
        i
          ..files = files
          ..path = files.first;
      }
      i
        ..title = name.trim()
        ..name = stem
        .._json = null;
      _changed();
      return true;
    } on FileSystemException {
      return false;
    }
  }

  /// Move finished files to another folder. Returns how many could not go.
  Future<int> move(Iterable<String> ids, String dir) async {
    var failed = 0;
    for (final id in ids.toList()) {
      final i = byId(id);
      if (i == null || i.state != ItemState.done || i.path == null) continue;
      try {
        var target = dir;
        final folder = FileSystemEntity.isDirectorySync(i.path!);
        if (folder) {
          target = engine.freePath(dir, p.basename(i.path!), '');
          Directory(target).createSync(recursive: true);
        }
        final files = <String>[];
        for (final f in i.files) {
          final to = engine.freePath(
            target,
            p.basenameWithoutExtension(f),
            p.extension(f),
          );
          try {
            await File(f).rename(to);
          } on FileSystemException {
            // Another drive: copy, and only then delete.
            await File(f).copy(to);
            await File(f).delete();
          }
          files.add(to);
        }
        if (folder) {
          try {
            Directory(i.path!).deleteSync();
          } on FileSystemException {
            // Other files are in it.
          }
        }
        i
          ..files = files
          ..path = folder ? target : files.first
          ..dir = dir
          .._json = null;
      } on FileSystemException {
        failed++;
      }
    }
    _changed();
    return failed;
  }

  // ---- numbers for the screens --------------------------------------------

  int get activeCount => items.where((i) => i.isActive).length;

  /// Combined speed of everything running.
  double get totalSpeed => items.fold(0, (s, i) => s + i.speed);

  static final _drives = RegExp('^/(Volumes|media|mnt|run/media|storage)/');

  static Future<bool> _driveIsAway(String path) async {
    final folder = Directory(p.dirname(path));
    if (await folder.exists()) return false;
    // One missing folder was deleted; a whole missing branch is a drive.
    return _drives.hasMatch(path) || !await folder.parent.exists();
  }

  /// Bytes done and in all, over everything under way whose size is known.
  (int, int) get totalProgress => items
      .where((i) => i.state == ItemState.running && i.total > 0 && !i.isLive)
      .fold((0, 0), (s, i) => (s.$1 + i.done, s.$2 + i.total));

  bool fileExists(DownloadItem i) =>
      i.path != null &&
      FileSystemEntity.typeSync(i.path!) != FileSystemEntityType.notFound;

  int get libraryBytes =>
      items.fold(0, (s, i) => s + (i.state == ItemState.done ? i.done : 0));
}

class _Failed implements Exception {
  const _Failed(this.kind, this.text);
  final String kind;
  final String text;
}

/// "1080p" or "Best audio" for a stored key.
String labelForKey(String key) {
  final bits = key.split(':');
  if (bits.first == 'a') return 'Best audio';
  final h = int.tryParse(bits.length > 1 ? bits[1] : '') ?? 0;
  return h == 0 || h > 10000 ? 'Best quality' : qualityLabel(h);
}

/// The plan of [c] with the subtitles and cover the recipe asks for.
Plan withExtras(Choice c, LinkResult r, Recipe recipe) {
  final media =
      c.kind == ChoiceKind.video ||
      c.kind == ChoiceKind.videoOnly ||
      c.kind == ChoiceKind.audio;
  if (!media) return c.plan;
  final extras = [
    for (final s in pickSubtitles(r.subtitles, recipe.subtitles))
      PartData(
        kind: PartKindData.http,
        url: s.url,
        ext: s.ext,
        role: PartRole.subtitle,
        lang: s.lang,
      ),
    if (recipe.cover && r.thumbnail != null)
      PartData(
        kind: PartKindData.http,
        url: r.thumbnail!,
        ext: 'img',
        role: PartRole.cover,
      ),
  ];
  if (extras.isEmpty) return c.plan;
  return switch (c.plan) {
    final EnginePlan e => EnginePlan(
      parts: [...e.parts, ...extras],
      ext: e.ext,
      mux: e.mux,
    ),
    final YtdlpPlan y => YtdlpPlan(
      pageUrl: y.pageUrl,
      formats: y.formats,
      ext: y.ext,
      extras: extras,
    ),
    final other => other,
  };
}

/// Subtitles for the wanted languages. A plain code takes the ones a person
/// wrote and falls back to nothing; `~en` also accepts automatic ones.
List<Subtitle> pickSubtitles(List<Subtitle> all, List<String> wanted) {
  final out = <Subtitle>[];
  for (final w in wanted) {
    final auto = w.startsWith('~');
    final lang = auto ? w.substring(1) : w;
    bool same(Subtitle s) =>
        s.lang == lang || s.lang.split('-').first == lang.split('-').first;
    final exact = all.where((s) => s.lang == lang && !s.auto);
    final near = all.where((s) => same(s) && !s.auto);
    final made = auto
        ? all.where((s) => same(s) && s.auto)
        : const <Subtitle>[];
    final s = exact.firstOrNull ?? near.firstOrNull ?? made.firstOrNull;
    if (s != null && !out.contains(s)) out.add(s);
  }
  return out;
}
