# Opium

A small native menu bar app (Objective-C / AppKit) that downloads audio or video from YouTube, SoundCloud and other yt-dlp-supported sites.
It installs its own `yt-dlp` and `ffmpeg` on first launch.

## Build
    ./build.sh
    open build/Opium.app

Needs Xcode or the Command Line Tools. Quit any running copy of Opium before rebuilding.

The Intel slice targets OS X 10.9+ (override with `MIN_X86=10.13 ./build.sh` if your toolchain
complains). An Apple Silicon slice (macOS 11+) is added automatically when the toolchain supports it.
Objective-C means no Swift runtime is needed on old systems.

## Formats
* **Audio:** MP3, M4A (AAC), Opus, OGG Vorbis, FLAC, WAV, with a bitrate choice for the lossy ones.
* **Video:** MP4 (H.264 + AAC where available, plays everywhere) or MKV, capped at 2160p, 1440p, 1080p, 720p, 480p or 360p.
  Above 1080p YouTube only offers VP9/AV1, which QuickTime may not play inside an MP4; use MKV (VLC/IINA) for 4K.
* Cover art is embedded for MP3, M4A and video; the other formats get metadata tags only.
* **Custom tags:** use the **Custom Tags…** popup to edit metadata in a Tag / Value table.

## Use
* **Menu bar icon:** "Download Link from Clipboard" is the quickest way. Copy a link, click, done.
  The icon shows the percentage while downloading and a ✓ when finished.
* **Window:** paste a supported link, pick quality, configure optional custom tags in their popup, then Download. Album and playlist links are processed as collections.
* **Show Opium in Dock** toggles menu-bar-only mode.
* **Install / Update Components…** re-downloads the latest yt-dlp (do this when YouTube changes).

Components live in `~/Library/Application Support/Opium/bin`. Existing copies in `~/bin`,
Homebrew or MacPorts are used too.

## Old OS X
The app itself runs on old systems, but the tools it installs have their own limits:
* Current yt-dlp builds need macOS 10.15+. On older systems Opium tries a legacy build, which may no longer exist.
* Very old systems may fail to connect to GitHub over HTTPS (outdated TLS/root certificates).
* The bundled ffmpeg 6.0 build may require a newer macOS than your system.
If a component won't run, Opium says so instead of failing silently.

## Icons
The app icon is a round, glossy OS X-style disc with a poppy, and the menu bar uses a matching poppy glyph
(`Resources/MenuIcon.png`, a template image so it follows light/dark menu bars).
`python3 tools/make_icon.py` regenerates both (needs Pillow and numpy); `python3 tools/make_icon.py squircle`
makes a modern rounded-square app icon instead.

## Note
YouTube's Terms of Service restrict downloading, and most music is copyrighted. Use this only for content you own,
that is openly licensed or public domain, or that you have permission to download.


## More supported sites, albums and playlists

Opium uses yt-dlp's extractor catalogue rather than a hard-coded list of services.
In addition to YouTube and SoundCloud, it can accept URLs from any site supported by
the installed yt-dlp version. Support varies by site and can change; some services
may require login cookies, authentication, or an updated yt-dlp build. See the
[yt-dlp supported sites list](https://github.com/yt-dlp/yt-dlp/blob/master/supportedsites.md).

Playlist and album URLs are downloaded as collections. Opium passes `--yes-playlist`
to yt-dlp so collection extraction is not suppressed. Whether a service exposes an
album as a playlist depends on that site's extractor.

## Custom tag editor

Choose **Custom Tags…** to open the editable Tag / Value table. Add or remove rows,
then choose **Done** to save them. Common keys include `title`, `artist`, `album`,
`album_artist`, `genre`, `date`, `track`, `disc`, `composer`, and `comment`.
Metadata embedding depends on the output format and the media's post-processing
support. Completion and failure are reported with native macOS alert popups.
