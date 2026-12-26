# Changelog

What changed in each version of yfdm, newest first.

## 1.1.0

Faster downloads, a lighter app and many new things to do. The look is the same.

**Faster**
- Connections share a file by speed: when one is slow, a faster one takes over the rest of its work.
- Streams ask again for a piece that hangs instead of waiting for it.
- Downloads carry on from the exact byte after a pause, a restart or a lost connection.
- Up to 32 connections per file.
- Links from a site you just used are read quicker, and a link you open again within twenty minutes is there at once.
- The next links in the queue are read before it is their turn.
- Progress redraws only what changed, start-up steps run side by side, and cover pictures are kept on the device.

**Fixed**
- YouTube links no longer stop at "Getting the link ready". yfdm first asks YouTube in a way that needs no slow unlocking. The old way works again too, and is the second try.
- YouTube videos no longer ask for a sign-in they don't need. When YouTube turns yfdm away all the same, yfdm says so and tries again by itself.
- iPhone, iPad and Mac get a video they can show. Some sites send their sharpest copy in a format (VP9 or AV1) that only plays its sound there. Those can still be picked, and say so.
- Save to Photos on iPhone asks only to add, and says why when a file isn't taken.
- When a site refuses a fresh address twice, the same video is fetched as a stream.
- Upright videos are named by their short side: 1080p is 1080 wide.
- Videos that have no sound at all download again.

**New for links**
- Type words instead of a link to search YouTube.
- Numbered links: `photo[01-20].jpg` brings in twenty files.
- Only the cover, or only the subtitles, without the video.
- yfdm remembers for each site whether you took video or audio, and the quality.

**New for files**
- Make a GIF from a video you have.
- Even volume, so quiet and loud ones play equally loud.
- Checksums, compared with the one the site gives you.
- Unpack ZIP files.

**New for the queue**
- A graph of the last minute's speed for each download.
- A slower speed at other hours, instead of waiting.
- Quit, sleep or shut down when everything is done, with a minute to change your mind (computers only, and no shut down on Mac).
- The computer stays awake while something downloads.

**New for the library**
- Undo after taking something off the list.
- Copy the links of what you ticked, or save all links as a text file.
- Tidy up takes off what was moved or deleted outside yfdm.
- The player repeats, jumps ten seconds and changes speed.

## 1.0.0

The first release: everything yfdm does, on Android, iPhone, Windows, macOS and Linux.

**Formats**
- Video as MP4, MKV or WebM up to 8K, with a choice of codec, 60 fps and HDR.
- Audio as MP3, M4A, Opus, FLAC or WAV, with a choice of bitrate. No extra program to install.
- Subtitles in the languages you pick, inside the video or as files next to it, automatic ones too.
- Another language for the sound, when the site has one.
- Cover, title, artist, date and chapters written into the file.
- Only a part of it, or one file per chapter.
- Sponsor segments left out.
- Convert or cut files you already have.

**Playlists and many links**
- Tick what you want, search the list, or type a range like 1-10, 15.
- One quality for the whole list, a folder per playlist, numbered files.
- Paste many links at once or open a text file.
- Follow a channel or playlist, and new items download by themselves.
- What you already have is left out.

**Queue and network**
- How many at once, connections per file, a speed limit for everything or for one download.
- Drag to reorder, pause all, resume all.
- Only at certain hours, only on Wi-Fi, through a proxy.
- Downloads carry on after a restart or a lost connection.
- Live streams record until they end or you stop them.
- Free space is checked before a download starts.

**Library**
- Search, sort and filter; rename, move, share or delete the real files.
- A preview for video, audio and pictures.
- A folder for each kind of file, and your own file names.
- History and storage used.

**Getting links in**
- Browser extension for Chrome, Edge and Firefox.
- A built-in browser that spots what a page plays.
- Watches copied links on computers, if you want.
- One tap to download with your own defaults.
- Save a page with its pictures as one file.

**The app**
- The new yf look, light and dark, on phones and computers.
- Notifications with progress and pause.
- Stays in the tray, opens at login.
- Backup and restore, update checks, and yt-dlp keeps itself up to date.
- Sign in to a site once and see or forget it later.
- Clear errors, with "Copy details" when you need to report one.
- `.deb` and AppImage for Linux.

**Fixed since the test builds**
- Two copies of the app could run at once on Windows and Linux.
- Some streams were saved without sound.
- MP3, 1440p and 4K were missing when ffmpeg wasn't installed.
- iPhones stopped downloading when the app left the screen.
- Streams were saved as `.ts` files.
- Long lists were cut short without a word.
