import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:yf_kit/yf_kit.dart';

import '../app/core.dart';
import '../core/backup.dart';
import '../core/extractor.dart';
import '../core/models.dart';
import '../core/naming.dart';
import '../core/settings.dart';
import '../core/updates.dart';
import '../platform/power.dart';
import 'files.dart';
import 'fmt.dart' as fmt;
import 'home.dart' show pushPage;
import 'library.dart';
import 'quality.dart';
import 'recipe_editor.dart';
import 'sign_in.dart';
import 'speed.dart';
import 'words.dart';

const _source = 'https://github.com/qa-p1/yfdm';

/// Rebuilds a page when a setting changes.
class _Live extends StatelessWidget {
  const _Live(this.builder);
  final Widget Function(BuildContext context, Settings s) builder;

  @override
  Widget build(BuildContext context) {
    final s = context.core.settings;
    return ListenableBuilder(
      listenable: s,
      builder: (context, _) => builder(context, s),
    );
  }
}

class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context) => _Live((context, s) {
    final core = context.core;
    final signedIn = SignInsPage.count(core);
    return YfPage(
      title: 'Settings',
      back: Navigator.of(context).canPop(),
      children: [
        YfSegmented<ThemeMode>(
          values: const [ThemeMode.system, ThemeMode.light, ThemeMode.dark],
          labels: const ['System', 'Light', 'Dark'],
          value: s.theme,
          onChanged: (t) => s.theme = t,
        ),
        YfCard.rows([
          YfRow(
            icon: Ph.slidersHorizontal,
            title: 'New downloads',
            detail: s.audioByDefault
                ? 'Audio, ${s.recipe.sound.label}'
                : 'Video, ${s.height == 0 ? 'best quality' : '${s.height}p'}, ${s.recipe.box.name.toUpperCase()}',
            onTap: () => pushPage(context, const DefaultsPage()),
          ),
          YfRow(
            icon: Ph.folder,
            title: 'Folders and names',
            detail: s.dir ?? core.downloads.usualDir,
            onTap: () => pushPage(context, const FoldersPage()),
          ),
          YfRow(
            icon: Ph.gauge,
            title: 'Queue and network',
            detail: [
              '${s.atOnce} at once',
              if (s.speedLimit > 0) 'up to ${fmt.speed(s.speedLimit)}',
              if (s.scheduled)
                '${clock(s.scheduleFrom)} to ${clock(s.scheduleTo)}',
            ].join(', '),
            onTap: () => pushPage(context, const NetworkPage()),
          ),
          YfRow(
            icon: Ph.userCircle,
            title: 'Sign-ins',
            detail: signedIn ?? 'For things only shown to signed-in people',
            onTap: () => pushPage(context, const SignInsPage()),
          ),
          YfRow(
            icon: Ph.clockCounterClockwise,
            title: 'History and storage',
            detail: '${core.history.entries.length} downloads so far',
            onTap: () => pushPage(context, const HistoryPage()),
          ),
        ]),
        const YfSection('This app'),
        YfCard.rows([
          YfSwitchRow(
            icon: Ph.bell,
            title: 'Tell me when it\'s done',
            detail: 'Also when something fails',
            value: s.notify,
            onChanged: (v) => s.notify = v,
          ),
          if (isDesktop) ...[
            YfSwitchRow(
              icon: Ph.clipboardText,
              title: 'Watch for copied links',
              detail: 'Offers a link as soon as you copy it',
              value: s.watchClipboard,
              onChanged: (v) => s.watchClipboard = v,
            ),
            YfSwitchRow(
              icon: Ph.tray,
              title: 'Keep running when closed',
              detail: Platform.isMacOS
                  ? 'yfdm stays in the menu bar'
                  : 'yfdm stays in the tray',
              value: s.keepInTray,
              onChanged: (v) => s.keepInTray = v,
            ),
            YfSwitchRow(
              icon: Ph.power,
              title: 'Open at login',
              value: s.startAtLogin,
              onChanged: (v) => s.startAtLogin = v,
            ),
          ],
        ]),
        const YfSection('Backup'),
        YfCard.rows([
          YfRow(
            icon: Ph.export,
            title: 'Save a backup',
            detail: 'Settings, followed lists and history. No sign-ins',
            onTap: () async {
              final ok = await exportText(
                context,
                'yfdm-backup.json',
                makeBackup(s, core.follows, core.history, core.version),
              );
              if (ok && context.mounted) showYfToast(context, 'Backup saved');
            },
          ),
          YfRow(
            icon: Ph.downloadSimple,
            title: 'Restore a backup',
            onTap: () async {
              final t = await importText(const ['json']);
              if (t == null || !context.mounted) return;
              showYfToast(
                context,
                restoreBackup(t, s, core.follows, core.history)
                    ? 'Backup restored'
                    : 'That file isn\'t a yfdm backup',
              );
            },
          ),
        ]),
        const YfSection('Updates'),
        const _Updates(),
        const YfSection('About'),
        YfCard.rows([
          YfRow(
            icon: Ph.puzzlePiece,
            title: 'Browser extension',
            detail: 'Send links from Chrome, Edge, Brave and Firefox',
            onTap: () => _open('$_source#browser-extension'),
          ),
          YfRow(
            icon: Ph.githubLogo,
            title: 'Source code',
            detail: 'Free and open, on GitHub',
            onTap: () => _open(_source),
          ),
          YfRow(
            icon: Ph.bug,
            title: 'Report a problem',
            onTap: () => _open('$_source/issues'),
          ),
          YfRow(
            icon: Ph.scroll,
            title: 'Licences',
            onTap: () => showLicensePage(
              context: context,
              applicationName: 'yfdm',
              applicationVersion: core.version,
            ),
          ),
        ]),
        Text(
          'yfdm ${core.version}. Please only download what you have the right to.',
          style: YfType.caption.copyWith(color: context.yf.inkSoft),
        ),
      ],
    );
  });

  static void _open(String url) =>
      launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
}

class _Updates extends StatefulWidget {
  const _Updates();

  @override
  State<_Updates> createState() => _UpdatesState();
}

class _UpdatesState extends State<_Updates> {
  String? _app;
  String? _page;
  String? _tool;
  String? _version;
  bool _appBusy = false;
  bool _toolBusy = false;

  @override
  void initState() {
    super.initState();
    Extractor.instance.version().then((v) {
      if (mounted) setState(() => _version = v);
    }, onError: (_) {});
  }

  Future<void> _checkApp() async {
    if (_page != null) {
      SettingsPage._open(_page!);
      return;
    }
    setState(() => _appBusy = true);
    final core = context.core;
    String say;
    try {
      final u = await findAppUpdate(core.engine, core.version);
      _page = u?.page;
      say = u == null
          ? 'You have the latest version'
          : 'Version ${u.version} is out. Tap to get it';
    } catch (_) {
      say = 'GitHub can\'t be reached right now';
    }
    if (mounted) {
      setState(() {
        _appBusy = false;
        _app = say;
      });
    }
  }

  Future<void> _checkTool() async {
    setState(() => _toolBusy = true);
    final core = context.core;
    String say;
    try {
      final v = await updateExtractor(
        core.engine,
        core.version,
        Directory.systemTemp.path,
      );
      say = v == null
          ? 'You have the latest version'
          : '$v is ready. It takes over when yfdm restarts';
    } catch (_) {
      say = 'The update couldn\'t be fetched right now';
    }
    if (mounted) {
      setState(() {
        _toolBusy = false;
        _tool = say;
      });
    }
  }

  @override
  Widget build(BuildContext context) => _Live(
    (context, s) => YfCard.rows([
      YfSwitchRow(
        icon: Ph.arrowsClockwise,
        title: 'Look for updates by itself',
        detail: 'Once a day',
        value: s.checkUpdates,
        onChanged: (v) => s.checkUpdates = v,
      ),
      YfRow(
        icon: Ph.downloadSimple,
        title: 'yfdm',
        detail: _appBusy
            ? 'Looking'
            : _app ?? 'Version ${context.core.version}',
        onTap: _appBusy ? null : _checkApp,
      ),
      YfRow(
        icon: Ph.plugsConnected,
        title: 'Site support',
        detail: _toolBusy
            ? 'Looking'
            : _tool ?? (_version == null ? 'yt-dlp' : 'yt-dlp $_version'),
        onTap: _toolBusy ? null : _checkTool,
      ),
    ]),
  );
}

class DefaultsPage extends StatelessWidget {
  const DefaultsPage({super.key});

  @override
  Widget build(BuildContext context) => _Live((context, s) {
    final audio = s.audioByDefault;
    return YfPage(
      title: 'New downloads',
      children: [
        YfCard.rows([
          YfSwitchRow(
            icon: Ph.lightning,
            title: 'One tap',
            detail: 'Start right away with these choices, without asking',
            value: s.oneTap,
            onChanged: (v) => s.oneTap = v,
          ),
          YfSwitchRow(
            icon: Ph.pushPin,
            title: 'Remember for each site',
            detail: 'Starts with what you last chose there',
            value: s.rememberSites,
            onChanged: (v) => s.rememberSites = v,
          ),
        ]),
        YfCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: YfSpace.l,
            children: [
              YfSegmented<bool>(
                values: const [false, true],
                labels: const ['Video', 'Audio'],
                value: audio,
                onChanged: (v) => s.audioByDefault = v,
              ),
              if (audio)
                SoundChooser(recipe: s.recipe, onChanged: (r) => s.recipe = r)
              else
                Labelled(
                  'Quality',
                  note: 'Or the nearest below it.',
                  child: HeightChips(
                    value: s.height,
                    onChanged: (h) => s.height = h,
                  ),
                ),
              RecipeEditor(
                recipe: s.recipe,
                kind: s.defaultKind,
                defaults: true,
                onChanged: (r) => s.recipe = r,
              ),
            ],
          ),
        ),
        if (s.recipe.skipSponsors) ...[
          const YfSection('What gets left out'),
          YfCard.rows([
            for (final e in Settings.sponsorKinds.entries)
              YfSwitchRow(
                icon: Ph.scissors,
                title: e.value,
                value: s.skipKinds.contains(e.key),
                onChanged: (v) => s.skipKinds = v
                    ? {...s.skipKinds, e.key}
                    : ({...s.skipKinds}..remove(e.key)),
              ),
          ]),
          Text(
            'Marked by viewers on SponsorBlock. yfdm never tells it which video you chose.',
            style: YfType.caption.copyWith(color: context.yf.inkSoft),
          ),
        ],
      ],
    );
  });
}

class FoldersPage extends StatelessWidget {
  const FoldersPage({super.key});

  @override
  Widget build(BuildContext context) => _Live((context, s) {
    final usual = context.core.downloads.usualDir;
    final c = context.yf;
    Future<void> pick(void Function(String?) set, String? now) async {
      if (now != null) {
        final reset = await showYfSheet<bool>(
          context,
          builder: (context) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: YfSpace.m,
            children: [
              Text(now, style: YfType.title.copyWith(color: context.yf.ink)),
              YfPrimaryButton(
                label: 'Choose another folder',
                icon: Ph.folderOpen,
                onTap: () => Navigator.of(context).pop(false),
              ),
              YfQuietButton(
                label: 'Back to the usual folder',
                icon: Ph.arrowCounterClockwise,
                onTap: () => Navigator.of(context).pop(true),
              ),
            ],
          ),
        );
        if (reset == null || !context.mounted) return;
        if (reset) return set(null);
      }
      final d = await chooseFolder(context);
      if (d != null) set(d);
    }

    return YfPage(
      title: 'Folders and names',
      children: [
        if (canChooseFolder)
          YfCard.rows([
            YfRow(
              icon: Ph.folder,
              title: 'Everything',
              detail: s.dir ?? usual,
              onTap: () => pick((d) => s.dir = d, s.dir),
            ),
            for (final (k, icon, title) in const [
              (ChoiceKind.video, Ph.filmStrip, 'Videos'),
              (ChoiceKind.audio, Ph.waveform, 'Audio'),
              (ChoiceKind.image, Ph.image, 'Pictures'),
              (ChoiceKind.file, Ph.file, 'Other files'),
            ])
              YfRow(
                icon: icon,
                title: title,
                detail: s.dirFor(k) ?? 'With everything else',
                onTap: () => pick((d) => s.setDirFor(k, d), s.dirFor(k)),
              ),
          ])
        else
          YfCard.rows([
            const YfRow(
              icon: Ph.folder,
              title: 'On My iPhone, yfdm',
              detail: 'Find your files in the Files app',
            ),
          ]),
        YfCard.rows([
          YfSwitchRow(
            icon: Ph.folders,
            title: 'A folder for each playlist',
            value: s.listFolders,
            onChanged: (v) => s.listFolders = v,
          ),
        ]),
        const YfSection('File names'),
        _NameCard(
          title: 'One video or song',
          value: s.fileName,
          usual: Settings.defaultName,
          onChanged: (v) => s.fileName = v,
        ),
        _NameCard(
          title: 'In a playlist',
          value: s.listFileName,
          usual: Settings.defaultListName,
          onChanged: (v) => s.listFileName = v,
        ),
        Text(
          'A word with nothing to fill in disappears. Names already on disk stay.',
          style: YfType.caption.copyWith(color: c.inkSoft),
        ),
      ],
    );
  });
}

class _NameCard extends StatefulWidget {
  const _NameCard({
    required this.title,
    required this.value,
    required this.usual,
    required this.onChanged,
  });
  final String title;
  final String value;
  final String usual;
  final ValueChanged<String> onChanged;

  @override
  State<_NameCard> createState() => _NameCardState();
}

class _NameCardState extends State<_NameCard> {
  late final _text = TextEditingController(text: widget.value);

  static const _example = NameParts(
    title: 'Harbour lights',
    uploader: 'Nordic Radio',
    artist: 'Mara Lind',
    site: 'YouTube',
    date: '20261212',
    quality: '1080p',
    playlist: 'Winter mix',
    number: 7,
    count: 24,
    id: 'k3Hx1',
  );

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _add(String word) {
    final sel = _text.selection;
    final at = sel.isValid ? sel.end : _text.text.length;
    final piece = '${at > 0 && _text.text[at - 1] != ' ' ? ' ' : ''}{$word}';
    _text.value = TextEditingValue(
      text: _text.text.replaceRange(at, at, piece),
      selection: TextSelection.collapsed(offset: at + piece.length),
    );
    _changed();
  }

  void _changed() {
    widget.onChanged(_text.text);
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final c = context.yf;
    final pattern = _text.text.trim().isEmpty ? widget.usual : _text.text;
    return YfCard(
      child: Labelled(
        widget.title,
        note: '${fillName(pattern, _example)}.mp4',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: YfSpace.s,
          children: [
            YfField(
              controller: _text,
              hint: widget.usual,
              onChanged: (_) => _changed(),
              trailing: _text.text == widget.usual
                  ? null
                  : YfIconButton(
                      icon: Ph.arrowCounterClockwise,
                      label: 'As it was',
                      color: c.surface,
                      onTap: () {
                        _text.text = widget.usual;
                        _changed();
                      },
                    ),
            ),
            YfChips<String>(
              inCard: true,
              scroll: true,
              choices: [
                for (final e in nameWords.entries)
                  if (!_text.text.contains('{${e.key}}'))
                    YfChoice(e.key, e.value, icon: Ph.plus),
              ],
              value: null,
              onChanged: _add,
            ),
          ],
        ),
      ),
    );
  }
}

class NetworkPage extends StatelessWidget {
  const NetworkPage({super.key});

  @override
  Widget build(BuildContext context) => _Live((context, s) {
    Future<void> time(int now, void Function(int) set) async {
      final t = await showTimePicker(
        context: context,
        initialTime: TimeOfDay(hour: now ~/ 60, minute: now % 60),
      );
      if (t != null) set(t.hour * 60 + t.minute);
    }

    return YfPage(
      title: 'Queue and network',
      children: [
        YfCard(
          child: Column(
            children: [
              YfSliderRow(
                label: 'At once',
                value: s.atOnce.toDouble(),
                min: 1,
                max: 10,
                unit: '',
                labelWidth: 110,
                onChanged: (v) => s.atOnce = v.round(),
              ),
              YfSliderRow(
                label: 'Connections',
                value: s.connections.toDouble(),
                min: 1,
                max: 32,
                unit: '',
                labelWidth: 110,
                onChanged: (v) => s.connections = v.round(),
              ),
            ],
          ),
        ),
        Text(
          'Connections are per file. More can be faster, but some sites don\'t like it.',
          style: YfType.caption.copyWith(color: context.yf.inkSoft),
        ),
        YfCard.rows([
          YfRow(
            icon: Ph.gauge,
            title: 'Speed limit',
            detail: s.speedLimit == 0 ? 'None' : fmt.speed(s.speedLimit),
            onTap: () async {
              final v = await askSpeed(context, s.speedLimit);
              if (v != null) s.speedLimit = v;
            },
          ),
          if (isPhone)
            YfSwitchRow(
              icon: Ph.wifiHigh,
              title: 'Only on Wi-Fi',
              detail: 'Mobile data stays untouched',
              value: s.wifiOnly,
              onChanged: (v) => s.wifiOnly = v,
            ),
          YfSwitchRow(
            icon: Ph.play,
            title: 'Carry on by itself',
            detail: 'After a restart or a lost connection',
            value: s.autoResume,
            onChanged: (v) => s.autoResume = v,
          ),
        ]),
        YfCard.rows([
          YfSwitchRow(
            icon: Ph.clock,
            title: 'Only at certain hours',
            detail: isPhone
                ? 'yfdm must be open or already downloading'
                : 'yfdm must be running',
            value: s.scheduled,
            onChanged: (v) => s.scheduled = v,
          ),
          if (s.scheduled) ...[
            YfRow(
              icon: Ph.play,
              title: 'From',
              detail: clock(s.scheduleFrom),
              onTap: () => time(s.scheduleFrom, (v) => s.scheduleFrom = v),
            ),
            YfRow(
              icon: Ph.pause,
              title: 'Until',
              detail: clock(s.scheduleTo),
              onTap: () => time(s.scheduleTo, (v) => s.scheduleTo = v),
            ),
            YfRow(
              icon: Ph.gauge,
              title: 'At other hours',
              detail: s.scheduleLimit == 0
                  ? 'Wait'
                  : 'Go on, up to ${fmt.speed(s.scheduleLimit)}',
              onTap: () async {
                final v = await askSpeed(
                  context,
                  s.scheduleLimit,
                  title: 'At other hours',
                  none: 'Wait',
                );
                if (v != null) s.scheduleLimit = v;
              },
            ),
          ],
        ]),
        if (isDesktop) ...[
          YfCard(
            child: ValueListenableBuilder(
              valueListenable: Power.afterwards,
              builder: (context, now, _) => Labelled(
                'When everything is done',
                note: 'Just this once, with a minute to change your mind.',
                child: YfChips<Afterwards>(
                  inCard: true,
                  choices: [
                    for (final a in Afterwards.choices) YfChoice(a, a.label),
                  ],
                  value: now,
                  onChanged: (a) => Power.afterwards.value = a,
                ),
              ),
            ),
          ),
          YfCard.rows([
            YfSwitchRow(
              icon: Ph.coffee,
              title: 'Stay awake',
              detail: 'The computer doesn\'t sleep while something downloads',
              value: s.stayAwake,
              onChanged: (v) => s.stayAwake = v,
            ),
          ]),
        ],
        const YfCard(child: _Proxy()),
      ],
    );
  });
}

/// "host:8080", "http://…" or "socks5://…"; null when it is none of these.
String? cleanProxy(String s) {
  final t = s.trim();
  if (t.isEmpty) return '';
  final u = Uri.tryParse(t.contains('://') ? t : 'http://$t');
  if (u == null ||
      u.host.isEmpty ||
      t.contains(RegExp(r'\s')) ||
      !const {'http', 'https', 'socks5', 'socks5h'}.contains(u.scheme))
    return null;
  return '$u';
}

class _Proxy extends StatefulWidget {
  const _Proxy();

  @override
  State<_Proxy> createState() => _ProxyState();
}

class _ProxyState extends State<_Proxy> {
  late final _text = TextEditingController(text: context.core.settings.proxy);

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _use() {
    final v = cleanProxy(_text.text);
    if (v == null) {
      showYfToast(context, 'Write it as host:port or socks5://host:port');
      return;
    }
    _text.text = v;
    context.core.settings.proxy = v;
    Extractor.instance.proxy = v.isEmpty ? null : v;
    context.core.resolver.forget();
    FocusManager.instance.primaryFocus?.unfocus();
    showYfToast(
      context,
      v.isEmpty ? 'No proxy' : 'Downloads go through ${Uri.parse(v).host}',
    );
  }

  @override
  Widget build(BuildContext context) => Labelled(
    'Proxy',
    note: 'Leave empty for a direct connection.',
    child: YfField(
      controller: _text,
      hint: 'socks5://127.0.0.1:1080',
      keyboard: TextInputType.url,
      onSubmitted: (_) => _use(),
      trailing: YfQuietButton(label: 'Use', expand: false, onTap: _use),
    ),
  );
}

class SignInsPage extends StatefulWidget {
  const SignInsPage({super.key});

  static String? count(YfdmCore core) {
    if (isDesktop) {
      final b = core.settings.browser;
      return b == null
          ? null
          : 'From ${browsers.firstWhere((x) => x.$1 == b, orElse: () => (b, b)).$2}';
    }
    final n = core.signIns.sites.length;
    return n == 0 ? null : (n == 1 ? core.signIns.sites.first : '$n sites');
  }

  @override
  State<SignInsPage> createState() => _SignInsPageState();
}

class _SignInsPageState extends State<SignInsPage> {
  final _site = TextEditingController();

  @override
  void dispose() {
    _site.dispose();
    super.dispose();
  }

  Future<void> _signIn(String site) async {
    final url = site.contains('://') ? site : 'https://$site';
    await signInFor(context, url);
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) => _Live((context, s) {
    final core = context.core;
    final c = context.yf;
    if (isDesktop) {
      return YfPage(
        title: 'Sign-ins',
        children: [
          Text(
            'Some things are only shown to signed-in people. yfdm can use the sign-ins of your own browser on this computer.',
            style: YfType.body.copyWith(color: c.inkSoft),
          ),
          YfCard(
            child: Labelled(
              'Browser',
              note: 'Firefox works best. Chrome and Edge often refuse, on Windows most of all, and must be closed first.',
              child: YfChips<String?>(
                inCard: true,
                choices: [
                  const YfChoice(null, 'None'),
                  for (final (id, name) in browsers) YfChoice(id, name),
                ],
                value: s.browser,
                onChanged: (b) => useBrowser(core, b),
              ),
            ),
          ),
        ],
      );
    }
    final sites = core.signIns.sites;
    return YfPage(
      title: 'Sign-ins',
      children: [
        Text(
          'Some things are only shown to signed-in people. Sign in once and yfdm can fetch them. It stays on this phone.',
          style: YfType.body.copyWith(color: c.inkSoft),
        ),
        if (sites.isNotEmpty)
          YfCard.rows([
            for (final x in sites)
              YfRow(
                icon: Ph.userCircle,
                title: x,
                trailing: YfIconButton(
                  icon: Ph.trash,
                  label: 'Forget $x',
                  onTap: () {
                    core.signIns.forgetSite(x);
                    Extractor.instance.cookieFile = core.signIns.cookieFile;
                    core.resolver.forget();
                    setState(() {});
                  },
                ),
              ),
          ]),
        YfField(
          controller: _site,
          hint: 'instagram.com',
          icon: Ph.globe,
          onPage: true,
          keyboard: TextInputType.url,
          onSubmitted: _signIn,
          trailing: YfQuietButton(
            label: 'Sign in',
            expand: false,
            onTap: () {
              if (_site.text.contains('.')) _signIn(_site.text.trim());
            },
          ),
        ),
      ],
    );
  });
}
