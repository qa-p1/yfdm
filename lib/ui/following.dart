import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../app/core.dart';
import '../core/follows.dart';
import '../core/models.dart';
import '../core/options.dart';
import '../core/recipe.dart';
import '../core/resolver.dart';
import 'artwork.dart';
import 'item_sheet.dart';
import 'link_sheet.dart';
import 'quality.dart';
import 'recipe_editor.dart';
import 'words.dart';

/// Channels and playlists whose new items download by themselves.
class FollowingPage extends StatefulWidget {
  const FollowingPage({super.key});

  @override
  State<FollowingPage> createState() => _FollowingPageState();
}

class _FollowingPageState extends State<FollowingPage> {
  bool _busy = false;

  Future<void> _add() async {
    final text = await askText(
      context,
      title: 'Follow a channel or playlist',
      button: 'Follow',
      hint: 'Paste its link',
    );
    final url = text == null ? null : extractUrl(text);
    if (!mounted || text == null) return;
    if (url == null) {
      showYfToast(context, 'That doesn\'t look like a link');
      return;
    }
    final core = context.core;
    if (core.follows.isFollowed(url)) {
      showYfToast(context, 'You already follow this one');
      return;
    }
    setState(() => _busy = true);
    final r = await core.resolver.resolve(followUrl(url), limit: 200);
    if (!mounted) return;
    setState(() => _busy = false);
    if (r.kind == LinkKind.playlist) {
      core.follows.add(r);
      showYfToast(
        context,
        'New items from now on download by themselves',
        action: 'Get older ones',
        onAction: () => openLink(context, url),
      );
    } else {
      showYfToast(
        context,
        r.issue == null
            ? 'That link is one item, not a channel or playlist'
            : issueTitle(r.issue!),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final core = context.core;
    final f = core.follows;
    return ListenableBuilder(
      listenable: Listenable.merge([f, core.settings]),
      builder: (context, _) => YfPage(
        title: 'Following',
        back: Navigator.of(context).canPop(),
        actions: [
          if (f.list.isNotEmpty)
            YfIconButton(
              icon: Ph.arrowsClockwise,
              label: 'Check all now',
              color: context.yf.surface,
              onTap: f.list.any((x) => x.checking) ? null : f.checkAll,
            ),
        ],
        bottom: f.list.isEmpty
            ? null
            : YfPrimaryButton(
                label: 'Follow another',
                icon: PhBold.plus,
                busy: _busy,
                onTap: _add,
              ),
        children: [
          if (f.list.isEmpty) ...[
            const SizedBox(height: 40),
            YfEmpty(
              icon: Ph.bell,
              title: 'Never miss a new one',
              detail: 'Follow a channel or playlist and yfdm downloads what gets added, while yfdm is open.',
              action: YfPrimaryButton(
                label: 'Follow a channel',
                icon: PhBold.plus,
                busy: _busy,
                onTap: _add,
              ),
            ),
          ] else ...[
            for (final x in f.list) _FollowCard(follow: x),
            const YfSection('Look for new items'),
            YfChips<int>(
              choices: const [
                YfChoice(1, 'Every hour'),
                YfChoice(6, 'Every 6 hours'),
                YfChoice(24, 'Once a day'),
              ],
              value: core.settings.followHours,
              onChanged: (h) => core.settings.followHours = h,
            ),
            Text(
              'yfdm looks while it is open.',
              style: YfType.caption.copyWith(color: context.yf.inkSoft),
            ),
          ],
        ],
      ),
    );
  }
}

class _FollowCard extends StatelessWidget {
  const _FollowCard({required this.follow});
  final Follow follow;

  @override
  Widget build(BuildContext context) {
    final c = context.yf;
    final f = follow;
    final failed = f.error != null && !f.checking;
    return YfCard(
      onTap: () =>
          showYfSheet<void>(context, builder: (_) => _FollowSheet(follow: f)),
      padding: const EdgeInsets.all(YfSpace.m),
      child: Row(
        spacing: YfSpace.m,
        children: [
          Artwork(
            url: f.thumbnail,
            icon: Ph.playlist,
            size: 50,
            radius: YfRadii.badge,
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 3,
              children: [
                Text(
                  f.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: YfType.strong.copyWith(color: c.ink),
                ),
                Text(
                  f.checking
                      ? 'Looking for new items'
                      : failed
                      ? problem(f.error)
                      : [
                          if (f.paused)
                            'Paused'
                          else if (f.checked != null)
                            'Checked ${ago(f.checked!, DateTime.now())}',
                          if (f.got > 0) '${f.got} downloaded',
                        ].join(', '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: YfType.caption.copyWith(
                    color: failed ? c.warn : c.inkSoft,
                  ),
                ),
              ],
            ),
          ),
          YfIconButton(
            icon: f.paused ? PhFill.play : PhFill.pause,
            label: f.paused ? 'Resume' : 'Pause',
            color: c.raised,
            onTap: () =>
                context.core.follows.change(f, (f) => f.paused = !f.paused),
          ),
        ],
      ),
    );
  }
}

class _FollowSheet extends StatelessWidget {
  const _FollowSheet({required this.follow});
  final Follow follow;

  @override
  Widget build(BuildContext context) {
    final f = follow;
    final follows = context.core.follows;
    return ListenableBuilder(
      listenable: follows,
      builder: (context, _) {
        final audio = f.kind == ChoiceKind.audio;
        final h = int.tryParse(f.key.split(':').elementAtOrNull(1) ?? '') ?? 0;
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: YfSpace.l,
          children: [
            Text(
              f.title,
              style: YfType.heading.copyWith(color: context.yf.ink),
            ),
            YfSegmented<bool>(
              values: const [false, true],
              labels: const ['Video', 'Audio'],
              value: audio,
              onChanged: (a) => follows.change(
                f,
                (f) => f
                  ..kind = a ? ChoiceKind.audio : ChoiceKind.video
                  ..key = a
                      ? 'a:best'
                      : keyForHeight(context.core.settings.height),
              ),
            ),
            if (audio)
              SoundChooser(
                recipe: f.recipe,
                onChanged: (r) => follows.change(f, (f) => f.recipe = r),
              )
            else
              HeightChips(
                value: h > 4320 ? 0 : rungFor(h == 0 ? 1080 : h),
                onChanged: (h) =>
                    follows.change(f, (f) => f.key = keyForHeight(h)),
              ),
            RecipeEditor(
              recipe: f.recipe,
              kind: f.kind,
              defaults: true,
              onChanged: (Recipe r) => follows.change(f, (f) => f.recipe = r),
            ),
            YfQuietButton(
              label: 'Check now',
              icon: Ph.arrowsClockwise,
              onTap: f.checking ? null : () => follows.check(f),
            ),
            YfQuietButton(
              label: 'Stop following',
              icon: Ph.bellSlash,
              danger: true,
              onTap: () {
                follows.remove(f);
                Navigator.of(context).pop();
              },
            ),
          ],
        );
      },
    );
  }
}
