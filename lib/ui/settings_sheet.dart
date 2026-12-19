import 'dart:io';

import 'package:material_ui/material_ui.dart';

import 'icons.dart';

import '../app/theme.dart';
import '../core/cookies.dart';
import '../core/downloads.dart';
import '../core/extractor.dart';
import '../core/prefs.dart';
import 'kit.dart';

Future<void> showSettingsSheet(
  BuildContext context, {
  required Prefs prefs,
  required Downloads downloads,
}) {
  final p = context.p;
  final body = _Settings(prefs: prefs, downloads: downloads);
  if (isWide(context)) {
    return showDialog(
      context: context,
      builder: (context) => Dialog(
        backgroundColor: p.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: body,
        ),
      ),
    );
  }
  return showModalBottomSheet(
    context: context,
    backgroundColor: p.surface,
    showDragHandle: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
    ),
    builder: (_) => body,
  );
}

class _Settings extends StatelessWidget {
  const _Settings({required this.prefs, required this.downloads});
  final Prefs prefs;
  final Downloads downloads;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: prefs,
      builder: (context, _) {
        final p = context.p;
        final desktop =
            Platform.isMacOS || Platform.isWindows || Platform.isLinux;
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(22, 8, 22, 22),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Settings',
                  style: Type.headline.copyWith(color: p.ink, fontSize: 24),
                ),
                const SizedBox(height: 22),
                Text('Look', style: Type.caption.copyWith(color: p.inkSoft)),
                const SizedBox(height: 8),
                Segmented<ThemeMode>(
                  values: const [
                    ThemeMode.system,
                    ThemeMode.light,
                    ThemeMode.dark,
                  ],
                  labels: const ['Auto', 'Light', 'Dark'],
                  value: prefs.themeMode,
                  onChanged: prefs.setTheme,
                ),
                const SizedBox(height: 22),
                Text(
                  'Saved to',
                  style: Type.caption.copyWith(color: p.inkSoft),
                ),
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: p.raised,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        PhosphorIconsRegular.folderSimple,
                        size: 20,
                        color: p.accent,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          Platform.isIOS
                              ? 'Files app  ›  On My iPhone  ›  yfdm'
                              : downloads.downloadDir,
                          style: Type.caption.copyWith(color: p.ink),
                        ),
                      ),
                      if (desktop)
                        IconButton(
                          tooltip: 'Open folder',
                          icon: Icon(
                            PhosphorIconsRegular.arrowSquareOut,
                            size: 18,
                            color: p.inkSoft,
                          ),
                          onPressed: () => Process.run(
                            Platform.isMacOS
                                ? 'open'
                                : (Platform.isWindows
                                      ? 'explorer'
                                      : 'xdg-open'),
                            [downloads.downloadDir],
                          ),
                        ),
                    ],
                  ),
                ),
                if (SignIns.instance.cookieFile != null ||
                    prefs.browser != null) ...[
                  const SizedBox(height: 22),
                  Text(
                    'Sign-ins',
                    style: Type.caption.copyWith(color: p.inkSoft),
                  ),
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.fromLTRB(14, 6, 6, 6),
                    decoration: BoxDecoration(
                      color: p.raised,
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          PhosphorIconsRegular.lockKey,
                          size: 20,
                          color: p.accent,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            prefs.browser != null
                                ? 'Using your ${prefs.browser![0].toUpperCase()}${prefs.browser!.substring(1)} sign-ins'
                                : 'Signed in to some sites',
                            style: Type.caption.copyWith(color: p.ink),
                          ),
                        ),
                        TextButton(
                          onPressed: () {
                            SignIns.instance.forget();
                            Extractor.instance
                              ..cookieFile = null
                              ..browser = null;
                            prefs.setBrowser(null);
                          },
                          child: Text(
                            'Forget',
                            style: Type.bodyStrong.copyWith(color: p.warn),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 22),
                Text(
                  'yfdm 1.0',
                  style: Type.caption.copyWith(color: p.inkFaint),
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
