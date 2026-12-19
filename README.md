# yfdm

Download anything from any link. Paste it, share it to yfdm, or drop it on the window, and pick what you want: a video in the quality you like, just the audio, the video without sound, the file itself, the images on a page, or the page.

<p>
<img src="docs/screenshots/home_empty_light.png" width="230">
<img src="docs/screenshots/sheet_media_light.png" width="230">
<img src="docs/screenshots/home_list_dark.png" width="230">
</p>

<img src="docs/screenshots/desktop_list_dark.png" width="700">

Runs on Android, iPhone and iPad, macOS, Windows and Linux.

## How it works

- **Flutter** draws the app: one screen, one link field, one list.
- **yt-dlp**, embedded with its own Python runtime on every platform (iPhone included), reads links from well over a thousand sites.
- **Rust** does the heavy lifting: multi-connection downloads with pause and resume, HLS and DASH streams (with AES-128), joining separate video and audio into one MP4 without re-encoding, reading pages for media, images and files, and a built-in JavaScript engine (QuickJS) for the checks YouTube puts in front of its videos.

Every link ends somewhere useful. Media sites give you a quality ladder; direct links give you the file; other pages give you whatever video, audio, images and files they hold, and always the page itself.

## Layout

| Path | What |
|---|---|
| `lib/` | Flutter app (`core/` logic, `ui/` screens) |
| `rust/` | Download engine (`yfdm_core`) |
| `python/src/` | Link extraction service around yt-dlp |
| `test/`, `rust/src/**/tests`, `python/tests/` | Tests |
| `test_preview/` | Renders the screens to PNGs for design review |
| `.github/workflows/build.yml` | Tests, real-site checks, builds for all platforms, draft releases |

## Building

Requires Flutter 3.50, Rust stable and Python 3.13 for packaging.

```sh
export SERIOUS_PYTHON_VERSION=3.13
export SERIOUS_PYTHON_SITE_PACKAGES=$PWD/build/site-packages
export SERIOUS_PYTHON_APP=$PWD/build/python-app
dart run serious_python:main package python/src -p Linux -r yt-dlp -r yt-dlp-ejs -r certifi
flutter build linux --release
```

Swap `Linux` for `Android`, `iOS`, `Darwin` or `Windows` (and the matching `flutter build`). Tagging `v*` builds everything in CI and drafts a GitHub release.

## Licenses

Bricolage Grotesque (SIL OFL 1.1) and Phosphor Icons (MIT) are bundled under `assets/`. yt-dlp is Unlicense; QuickJS is MIT.
