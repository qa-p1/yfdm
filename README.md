<img src="assets/icon/icon_rounded.png" width="96" alt="yfdm icon">

# yfdm

**Your fav download manager.** Paste a link, share it to yfdm or drop it on the window, and pick what you want: a video in the quality you like, just the audio, a whole playlist, the pictures on a page, or the file itself.

Free, open source, no account, no ads. Android, iPhone and iPad, Windows, Mac and Linux.

<p>
<img src="docs/screenshots/home_empty_light.png" width="200" alt="The home screen, light">
<img src="docs/screenshots/link_light.png" width="200" alt="Choosing a quality">
<img src="docs/screenshots/home_list_dark.png" width="200" alt="Downloads running, dark">
<img src="docs/screenshots/library.png" width="200" alt="The library">
</p>

<img src="docs/screenshots/desktop_dark.png" width="820" alt="yfdm on a computer">

## What it does

- **Formats:** MP4, MKV and WebM up to 8K with 60 fps and HDR, MP3, M4A, Opus, FLAC and WAV. Subtitles, chapters, cover and tags go into the file, or you take only the cover or the subtitles. Cut a part out, split by chapters, leave sponsors out, even out the volume, make a GIF.
- **Search:** type a few words instead of a link and pick from what YouTube finds.
- **Playlists and many links:** tick what you want, follow channels, skip what you have.
- **Queue:** speed limits, order, hours, Wi-Fi only, proxy. Carries on after a restart. A computer can stay awake for it, and quit yfdm, sleep or shut down when it is done.
- **Library:** search, sort, rename, move and convert, with previews, checksums and unpacking of ZIP files.
- **Everywhere:** share sheet, tray, notifications, browser extension.

The [changelog](CHANGELOG.md) has the full list. yfdm doesn't break copy protection (DRM), and what you download is your responsibility.

## Get it

Get the file for your system from [Releases](https://github.com/qa-p1/yfdm/releases).

- **Android:** `yfdm-android-arm64.apk` for most phones, `yfdm-android-universal.apk` for any device. Allow installs from your browser or file manager when asked. A test build from before has to be uninstalled first.
- **iPhone and iPad:** `yfdm-ios-unsigned.ipa`. It is unsigned, so a sideloading tool (AltStore, SideStore, Sideloadly) signs it with your Apple ID. Apple stops apps a few seconds after they leave the screen, so while something downloads yfdm plays silence in the background, which keeps it going. It stops as soon as the queue is empty.
- **Windows:** `yfdm-windows-x64-setup.exe`, or the portable `yfdm-windows-x64.zip`. SmartScreen may warn about an unknown publisher. Choose More info, then Run anyway.
- **Mac (Apple silicon and Intel):** `yfdm-macos.dmg`. Apple doesn't know this app. If macOS blocks it, open System Settings, Privacy & Security, and choose Open Anyway.
- **Linux:** `yfdm-linux-x64.deb` for Ubuntu, Debian and Mint. For any other Linux, `yfdm-linux-x64.AppImage` or `yfdm-linux-x64.tar.gz`, which use your system's GTK 3, json-glib and X11 libraries.

## How it works

- **Flutter** draws the app with `yf_kit`, the design kit all yf apps share.
- **yt-dlp**, embedded with its own Python runtime on every platform (iPhone included), reads links from well over a thousand sites.
- **FFmpeg**, built in, joins, converts, cuts and tags.
- **Rust** does the heavy lifting: multi-connection downloads that hand work from slow connections to fast ones, with pause and resume, HLS and DASH streams (with AES-128), reading pages for media, images and files, and a built-in JavaScript engine (QuickJS) for the checks YouTube puts in front of its videos.

Every link ends somewhere useful. Media sites give you a quality ladder; direct links give you the file; other pages give you whatever video, audio, images and files they hold, and always the page itself.

## Privacy

yfdm has no account, no ads and no analytics. It goes online for this:

- **Your links:** the sites you give it, to read and download them. The built-in browser searches with DuckDuckGo when you type words instead of a link.
- **Search:** words you type in the link field go to YouTube. Nothing is sent while you are still typing.
- **Updates:** once a day it asks GitHub for a newer yfdm and PyPI for a newer yt-dlp. You can switch off "Look for updates by itself" in Settings.
- **Sponsors:** only when you leave sponsors out, it asks SponsorBlock. It sends the first four characters of a hash of the video's id, so the service never learns which video it is.

The small pictures next to your downloads are kept on your device, up to 150 MB, so they aren't fetched again each time.

Sign-ins stay on your device. On phones you sign in inside yfdm's own browser and its cookies are kept in a file. On computers yfdm reads the sign-in from your own browser when you ask.

## Browser extension

One click sends a page, link, video or a whole selection of links from the browser to yfdm on the same computer. Nothing goes anywhere else.

1. Download `yfdm-browser-extension.zip` from [Releases](https://github.com/qa-p1/yfdm/releases) and unpack it.
2. Chrome, Edge, Brave: open `chrome://extensions`, turn on Developer mode, choose Load unpacked and pick the folder.
3. Firefox: open `about:debugging#/runtime/this-firefox`, choose Load Temporary Add-on and pick `manifest.json`. Firefox forgets it when it closes, because only add-ons signed by Mozilla stay.

The first time, the browser asks whether it may open yfdm. Shortcut: Alt+Shift+Y.

## Build it

You need Flutter 3.50, Rust stable and Python 3.13 for packaging.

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

## Where things are

- `lib/`: the Flutter app. `core/` is the logic, `platform/` the system parts, `ui/` the screens.
- `packages/yf_kit/`: the [shared design kit](packages/yf_kit/README.md).
- `extension/`: the browser extension.
- `rust/`: the download engine (`yfdm_core`).
- `python/src/`: the link extraction service around yt-dlp.
- `test/`, `rust/src/**/tests`, `python/tests/`: the tests.
- `test_preview/`: renders the screens to PNGs for design review.
- `.github/workflows/build.yml`: tests, real-site checks, builds for all platforms, draft releases.
- [AGENTS.md](AGENTS.md): rules for working on the code and the docs.

## The yf series

- [yfdm](https://github.com/qa-p1/yfdm): your fav download manager.
- [yfmp](https://github.com/qa-p1/yfmp): your fav music player.
- [yfme](https://github.com/qa-p1/yfme): your fav me, one private chat with yourself.
- [yfph](https://github.com/qa-p1/yfph): your phone as the hardware your computer is missing.
- [yfvp](https://github.com/qa-p1/yfvp): your fav video player.

## Licence

[MIT](LICENSE). What yfdm is built on is in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
