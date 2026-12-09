<p align="center">
  <img src="Assets/opiumdl.png" width="450" alt="Opium">
</p>

<h1 align="center">Opium</h1>
<p align="center">A media downloader for legacy, and modern macOS.</p>
<p align="center">
  <img src="https://img.shields.io/badge/Language-Objective--C-purple?style=flat-square" />
  <img src="https://img.shields.io/github/v/release/vexitocin/opiumdl?style=flat-square&label=Latest%20Release&color=purple" />
  <img src="https://img.shields.io/badge/macOS-10.13+-purple?style=flat-square&logo=apple&logoColor=white" />
</p>




### Supported macOS versions:
opiumdl currently supports macOS 10.13 and later:
- OS X 10.13 High Sierra
- OS X 10.14 Mojave
- OS X 10.15 Catalina
- macOS 11 Big Sur
- macOS 12 Monterey
- macOS 13 Ventura 
- macOS 14 Sonoma 
- macOS 15 Sequoia 
- macOS 26 Tahoe *(Untested)*
- macOS 27 Golden Gate *(Untested)*

Untested OS Versions **SHOULD** work, but *I haven't* tested them myself.

Any OS X Version before 10.13 **MAY** work, **EXCEPT big cats!**

### Apple Silicon:
Apple Silicon support is Beta!

macOS 11+ only, as Apple Silicon released with Big Sur.

### Features:

- YouTube and SoundCloud download in mp3, m4a, wav, flac, ogg and opus.
- YouTube Video download in mp4 and mov, up to 4K if available.
- Custom Tags for Audio
- Lossless audio
- Auto Tags for Audio
- Playlist and Album downloading
- Download queue for multiple links
- Advanced custom tag editor with presets, search, duplicate, reorder, and cleanup
- Custom yt-dlp filename templates
- Download history with duplicate-link warnings
- System notifications and quick playback of the latest download

### Build and package

The macOS GitHub Actions workflow builds a universal app and creates an installer
package. Run it from the Actions tab, push to `main`, or push a `v*` tag.
Tag builds publish `Opium.pkg` and its SHA-256 checksum to a GitHub release.
Use **Check for Opium Updates…** in the menu bar menu to find and open the latest
release installer. macOS Installer will ask you to approve installation.

### Issues and Pull Requests:
If you encounter a Bug, or would like to contribute to opiumdl, you can!

All support is appreciated <3
