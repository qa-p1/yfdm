# Third-party notices

yfdm is MIT-licensed. It bundles or links these components under their own licences. Licences of all Dart and Flutter packages are also in the app, under Settings.

| Component | Use | Licence |
|---|---|---|
| [Flutter](https://github.com/flutter/flutter) and the Dart SDK | Framework and runtime | BSD-3-Clause |
| [FFmpeg](https://ffmpeg.org) through [ffmpeg_kit_flutter_new_audio](https://pub.dev/packages/ffmpeg_kit_flutter_new_audio) | Joining, converting, cutting, tags | LGPL-3.0 |
| LAME, Opus, Vorbis, Speex, TwoLAME, Shine, SoXR, opencore-amr (inside that FFmpeg build) | Audio formats | LGPL, BSD and Apache-2.0 |
| [yt-dlp](https://github.com/yt-dlp/yt-dlp) and yt-dlp-ejs | Reading links | Unlicense |
| [Python](https://www.python.org) through [serious_python](https://pub.dev/packages/serious_python) | Runs yt-dlp | PSF-2.0, Apache-2.0 |
| [QuickJS](https://bellard.org/quickjs/) through [rquickjs](https://github.com/DelSkayn/rquickjs) | Runs the checks some sites need | MIT |
| [certifi](https://github.com/certifi/python-certifi) | Root certificates | MPL-2.0 |
| [Bricolage Grotesque](https://github.com/ateliertriay/bricolage) | Typeface | SIL Open Font License 1.1 |
| [Phosphor Icons](https://phosphoricons.com) | Icons | MIT |

FFmpeg and its libraries are linked dynamically, so you can replace them with your own build of the same version.
