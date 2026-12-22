# yfdm

Your fav download manager. Paste a link, share it to yfdm or drop it on the window, and pick what you want: a video in the quality you like, just the audio, a whole playlist, the pictures on a page, or the file itself.

Free, open source, no account, no ads. Runs on Android, iPhone and iPad, macOS, Windows and Linux.

<p>
<img src="docs/screenshots/home_empty_light.png" width="200" alt="The home screen, light">
<img src="docs/screenshots/link_light.png" width="200" alt="Choosing a quality">
<img src="docs/screenshots/home_list_dark.png" width="200" alt="Downloads running, dark">
<img src="docs/screenshots/library.png" width="200" alt="The library">
</p>

<img src="docs/screenshots/desktop_dark.png" width="820" alt="yfdm on a computer">

## What it does

- **Formats**: MP4, MKV and WebM up to 8K with 60 fps and HDR, MP3, M4A, Opus, FLAC and WAV. Subtitles, chapters, cover and tags go into the file. Cut a part out, split by chapters, leave sponsors out.
- **Playlists and many links**: tick what you want, follow channels, skip what you have.
- **Queue**: speed limits, order, hours, Wi-Fi only, proxy. Carries on after a restart.
- **Library**: search, sort, rename, move and convert, with previews.
- **Everywhere**: share sheet, tray, notifications, browser extension.

The [changelog](CHANGELOG.md) has the full list. yfdm doesn't break copy protection (DRM), and what you download is your responsibility.

## Install

Get the file for your system from [Releases](https://github.com/qa-p1/yfdm/releases).

**iPhone.** The IPA is unsigned: a sideloading tool (AltStore, SideStore, Sideloadly) signs it with your Apple ID. Apple stops apps a few seconds after they leave the screen, so while something downloads yfdm plays silence in the background, which keeps it going. It stops as soon as the queue is empty.

## Browser extension

One click sends a page, link, video or a whole selection of links from the browser to yfdm on the same computer. Nothing goes anywhere else.

1. Download `yfdm-browser-extension.zip` from [Releases](https://github.com/qa-p1/yfdm/releases) and unpack it.
2. Chrome, Edge, Brave: open `chrome://extensions`, turn on Developer mode, choose Load unpacked and pick the folder.
3. Firefox: open `about:debugging#/runtime/this-firefox`, choose Load Temporary Add-on and pick `manifest.json`. Firefox forgets it when it closes, because only add-ons signed by Mozilla stay.

The first time, the browser asks whether it may open yfdm. Shortcut: Alt+Shift+Y.

## How it works

- **Flutter** draws the app with `yf_kit`, the design kit all yf apps share.
- **yt-dlp**, embedded with its own Python runtime on every platform (iPhone included), reads links from well over a thousand sites.
- **FFmpeg**, built in, joins, converts, cuts and tags.
- **Rust** does the heavy lifting: multi-connection downloads with pause and resume, HLS and DASH streams (with AES-128), reading pages for media, images and files, and a built-in JavaScript engine (QuickJS) for the checks YouTube puts in front of its videos.

Every link ends somewhere useful. Media sites give you a quality ladder; direct links give you the file; other pages give you whatever video, audio, images and files they hold, and always the page itself.

## Layout

| Path | What |
|---|---|
| `lib/` | Flutter app (`core/` logic, `platform/` system parts, `ui/` screens) |
| `packages/yf_kit/` | The shared design kit |
| `extension/` | Browser extension |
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

Swap `Linux` for `Android`, `iOS`, `Darwin` or `Windows` (and the matching `flutter build`). On Linux the build needs `libgtk-3-dev libx11-dev libxi-dev libjson-glib-dev ninja-build clang cmake pkg-config`. `tool/linux_packages.sh` makes the `.deb` and the AppImage.

Checks before a push:

```sh
flutter analyze --no-fatal-infos && flutter test
cargo test --manifest-path rust/Cargo.toml
(cd python && python -m unittest discover -s tests -p 'test_*.py')
(cd packages/yf_kit && dart run tool/kit.dart check && flutter test)
```

Running the Build workflow with a version (or tagging `v*`) builds everything and drafts a release.

### Android signing key

Android only installs an update over an app signed with the same key. Make one once and keep it safe:

```sh
keytool -genkeypair -v -keystore yfdm.jks -alias yfdm -keyalg RSA -keysize 4096 -validity 20000
base64 -w0 yfdm.jks
```

Save the base64 text as the repository secret `ANDROID_KEYSTORE_BASE64` and the password as `ANDROID_KEYSTORE_PASSWORD`. For builds on your own machine, put `storeFile`, `storePassword` and `keyAlias=yfdm` into `android/key.properties`.

## Licence

[MIT](LICENSE). What yfdm is built on is in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
