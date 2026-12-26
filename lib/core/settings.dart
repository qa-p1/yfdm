import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart' show ThemeMode;

import 'models.dart';
import 'recipe.dart';
import 'store.dart';

/// Everything the user can set, kept in one JSON file.
class Settings extends ChangeNotifier {
  Settings(File file) : _store = JsonFile(file);
  final JsonFile _store;
  Map<String, Object?> _j = {};

  Future<void> load() async {
    final j = await _store.read();
    if (j is Map) _j = j.cast<String, Object?>();
  }

  Future<void> flush() => _store.flush();

  Map<String, Object?> export() => Map.of(_j);

  /// Folders belong to the device, so a backup from another one leaves them.
  void import(Map<String, Object?> j) {
    _j = {
      ...j,
      for (final k in _j.keys)
        if (k.startsWith('dir')) k: _j[k],
    }..removeWhere((k, _) => k.startsWith('dir') && !_j.containsKey(k));
    _changed();
  }

  void _changed() {
    _store.write(() => _j);
    notifyListeners();
  }

  T _get<T>(String k, T or) {
    final v = _j[k];
    return v is T ? v : or;
  }

  void _set(String k, Object? v) {
    if (_j[k] == v) return;
    v == null ? _j.remove(k) : _j[k] = v;
    _changed();
  }

  // ---- look ----
  ThemeMode get theme =>
      ThemeMode.values.asNameMap()[_j['theme']] ?? ThemeMode.system;
  set theme(ThemeMode v) => _set('theme', v.name);

  // ---- where files go ----
  /// Null for the usual folder.
  String? get dir => _get<String?>('dir', null);
  set dir(String? v) => _set('dir', v);

  /// A folder of its own for one kind of file, or null.
  String? dirFor(ChoiceKind k) => _get<String?>('dir.${_group(k)}', null);
  void setDirFor(ChoiceKind k, String? v) => _set('dir.${_group(k)}', v);
  static String _group(ChoiceKind k) => switch (k) {
    ChoiceKind.video || ChoiceKind.videoOnly => 'video',
    ChoiceKind.audio => 'audio',
    ChoiceKind.image => 'image',
    ChoiceKind.file || ChoiceKind.page => 'file',
  };

  static const defaultName = '{title}';
  static const defaultListName = '{number} {title}';
  String get fileName => _get('name', defaultName);
  set fileName(String v) => _set('name', v.trim().isEmpty ? null : v.trim());
  String get listFileName => _get('listName', defaultListName);
  set listFileName(String v) =>
      _set('listName', v.trim().isEmpty ? null : v.trim());
  bool get listFolders => _get('listFolders', true);
  set listFolders(bool v) => _set('listFolders', v);

  // ---- queue and network ----
  int get atOnce => _get('atOnce', 3).clamp(1, 10);
  set atOnce(int v) => _set('atOnce', v);
  int get connections => _get('connections', 8).clamp(1, 32);
  set connections(int v) => _set('connections', v);

  /// Bytes per second; 0 for no limit.
  int get speedLimit => _get('speedLimit', 0);
  set speedLimit(int v) => _set('speedLimit', v);
  bool get wifiOnly => _get('wifiOnly', false);
  set wifiOnly(bool v) => _set('wifiOnly', v);
  bool get autoResume => _get('autoResume', true);
  set autoResume(bool v) => _set('autoResume', v);
  bool get queuePaused => _get('queuePaused', false);
  set queuePaused(bool v) => _set('queuePaused', v);
  String get proxy => _get('proxy', '');
  set proxy(String v) => _set('proxy', v.trim().isEmpty ? null : v.trim());
  bool get scheduled => _get('scheduled', false);
  set scheduled(bool v) => _set('scheduled', v);

  /// Minutes after midnight.
  int get scheduleFrom => _get('scheduleFrom', 60);
  set scheduleFrom(int v) => _set('scheduleFrom', v);
  int get scheduleTo => _get('scheduleTo', 7 * 60);
  set scheduleTo(int v) => _set('scheduleTo', v);

  /// How fast to go outside the scheduled hours; 0 to wait for them.
  int get scheduleLimit => _get('scheduleLimit', 0);
  set scheduleLimit(int v) => _set('scheduleLimit', v);

  /// The limit on everything at this moment; 0 for none.
  int limitAt(DateTime now) {
    if (scheduleLimit == 0 || inSchedule(now)) return speedLimit;
    return speedLimit == 0 || scheduleLimit < speedLimit
        ? scheduleLimit
        : speedLimit;
  }

  bool inSchedule(DateTime now) {
    if (!scheduled || scheduleFrom == scheduleTo) return true;
    final m = now.hour * 60 + now.minute;
    return scheduleFrom < scheduleTo
        ? m >= scheduleFrom && m < scheduleTo
        : m >= scheduleFrom || m < scheduleTo;
  }

  // ---- defaults for new downloads ----
  bool get audioByDefault => _get('audioFirst', false);
  set audioByDefault(bool v) {
    if (v == audioByDefault) return;
    // A new usual choice counts everywhere again.
    _j.remove('sites');
    _set('audioFirst', v);
  }

  /// The height to aim for; 0 for the best there is.
  int get height => _get('height', 1080);
  set height(int v) {
    if (v == height) return;
    _j.remove('sites');
    _set('height', v);
  }

  bool get oneTap => _get('oneTap', false);
  set oneTap(bool v) => _set('oneTap', v);

  /// Start with what was last chosen for the same site.
  bool get rememberSites => _get('remember', true);
  set rememberSites(bool v) => _set('remember', v);

  Map<String, Object?> get _sites => _get<Map>('sites', const {}).cast();

  /// Video or audio, and how high, as last picked for [site].
  ({bool audio, int height}) choiceFor(String? site) {
    final j = rememberSites && site != null ? _sites[site] : null;
    return (
      audio: j is Map && j['audio'] is bool
          ? j['audio'] as bool
          : audioByDefault,
      height: j is Map && j['height'] is int ? j['height'] as int : height,
    );
  }

  /// [height] null leaves what was known about it.
  void rememberChoice(String? site, {required bool audio, int? height}) {
    if (!rememberSites || site == null) return;
    final now = choiceFor(site);
    if (now == (audio: audio, height: height ?? now.height)) return;
    final all = {..._sites}..remove(site);
    all[site] = {'audio': audio, 'height': height ?? now.height};
    while (all.length > 200) {
      all.remove(all.keys.first);
    }
    _set('sites', all);
  }

  Recipe get recipe {
    final r = _j['recipe'];
    return r is Map ? Recipe.fromJson(r.cast()) : const Recipe();
  }

  /// Trimming and splitting belong to one download, never to the next.
  set recipe(Recipe r) => _set(
    'recipe',
    r.copyWith(start: () => null, end: () => null, split: false).toJson(),
  );

  ChoiceKind get defaultKind =>
      audioByDefault ? ChoiceKind.audio : ChoiceKind.video;
  String get defaultKey =>
      audioByDefault ? 'a:best' : 'v:${height == 0 ? 99999 : height}';

  /// SponsorBlock's names for what gets skipped.
  static const sponsorKinds = {
    'sponsor': 'Paid promotion',
    'selfpromo': 'Self promotion',
    'interaction': 'Reminders to subscribe',
    'intro': 'Intros',
    'outro': 'End cards and credits',
  };
  Set<String> get skipKinds => _get<List>('skip', const [
    'sponsor',
    'selfpromo',
    'interaction',
  ]).cast<String>().toSet();
  set skipKinds(Set<String> v) => _set('skip', v.toList());

  // ---- the app itself ----
  /// Desktop: the browser whose sign-ins are used.
  String? get browser => _get<String?>('browser', null);
  set browser(String? v) => _set('browser', v);
  bool get notify => _get('notify', true);
  set notify(bool v) => _set('notify', v);
  bool get watchClipboard => _get('clipboard', false);
  set watchClipboard(bool v) => _set('clipboard', v);
  bool get keepInTray => _get('tray', false);
  set keepInTray(bool v) => _set('tray', v);

  /// Desktop: the computer doesn't fall asleep in the middle of a download.
  bool get stayAwake => _get('awake', true);
  set stayAwake(bool v) => _set('awake', v);
  bool get startAtLogin => _get('login', false);
  set startAtLogin(bool v) => _set('login', v);
  bool get checkUpdates => _get('updates', true);
  set checkUpdates(bool v) => _set('updates', v);
  DateTime get lastUpdateCheck =>
      DateTime.fromMillisecondsSinceEpoch(_get('updateCheck', 0));
  set lastUpdateCheck(DateTime v) =>
      _set('updateCheck', v.millisecondsSinceEpoch);
  int get followHours => _get('followHours', 6);
  set followHours(int v) => _set('followHours', v);
}
