<div align="center">

<img src=".github/assets/banner.svg" width="100%" alt="Cadence: YouTube Music, reimagined for iPhone" />

**Version 3.5 · iOS 17.0+ · Native SwiftUI + mpv**

[![iOS 17+](https://img.shields.io/badge/iOS-17%2B-black?logo=apple)](#install)
[![SwiftUI](https://img.shields.io/badge/Swift-SwiftUI-F05138?logo=swift&logoColor=white)](Cadence)
[![Player: mpv](https://img.shields.io/badge/player-mpv-691f69)](https://mpv.io)
[![License: GPLv3](https://img.shields.io/badge/license-GPLv3-blue)](LICENSE.txt)
[![Release](https://img.shields.io/github/v/release/dmtr5140/Cadence?include_prereleases&label=release)](https://github.com/dmtr5140/Cadence/releases)

A native YouTube Music client for iPhone — ad-free playback powered by `mpv`, Apple Music–style syllable karaoke, full-screen Canvas, dynamic artist pages, and optional multi-source fallback.

<br />

<table>
  <tr>
    <td align="center" width="33%"><img src=".github/assets/screenshots/player.jpg" width="100%" alt="Full Player" /></td>
    <td align="center" width="33%"><img src=".github/assets/screenshots/lyrics.jpg" width="100%" alt="Syllable Karaoke" /></td>
    <td align="center" width="33%"><img src=".github/assets/screenshots/artist.jpg" width="100%" alt="Artist Page" /></td>
  </tr>
  <tr>
    <td align="center"><sub><b>Player &amp; Canvas</b></sub></td>
    <td align="center"><sub><b>Syllable Karaoke</b></sub></td>
    <td align="center"><sub><b>Edge-to-Edge Artist Hero</b></sub></td>
  </tr>
</table>

</div>

---

## Highlights

| | |
| --- | --- |
| **Apple-Grade Lyrics & Karaoke** | 10 lyric providers, Apple TTML syllable timing, per-letter karaoke fallback, background vocals, per-track timing offset, and inline translations. |
| **Full-Screen & Lock Screen Canvas** | Looping motion visuals behind the player, lyrics, and **iOS 26+ Lock Screen** (`MPMediaItemAnimatedArtwork`) — Spotify Canvas, Apple Music motion artwork, custom YouTube clip trimming, or your own video from Photos, plus optional live **Lock Screen Lyrics**. |
| **Dynamic Artist Pages** | Edge-to-edge artist video and photography, artist-tinted gradients, custom artist wordmarks, Latest Release card, and quick biographies from Wikipedia in **About**. |
| **Your Wave** | Personal radio seeded from your liked tracks — weighted toward what you actually replay, balanced by artist, with covers/slowed/nightcore variants filtered out. |
| **Multi-Source Search & Fallback** | YouTube Music out of the box, with optional **SoundCloud** and **Yandex Music** integration when you want alternative streams or cross-catalogue search. |
| **iOS 17 to iOS 27** | Native **Liquid Glass** on iOS 26+ with tuned frosted-material layouts and smooth performance back to **iOS 17.0**. |

---

## Screenshots

<details open>
<summary><b>Browse, Canvas, Search &amp; Settings</b></summary>
<br />

<table>
  <tr>
    <td align="center" width="25%"><img src=".github/assets/screenshots/home.jpg" width="100%" alt="Home" /></td>
    <td align="center" width="25%"><img src=".github/assets/screenshots/home-gradient.jpg" width="100%" alt="Home Gradient" /></td>
    <td align="center" width="25%"><img src=".github/assets/screenshots/explore.jpg" width="100%" alt="Explore" /></td>
    <td align="center" width="25%"><img src=".github/assets/screenshots/library.jpg" width="100%" alt="Library" /></td>
  </tr>
  <tr>
    <td align="center"><sub>Home</sub></td>
    <td align="center"><sub>Tinted Home</sub></td>
    <td align="center"><sub>Explore</sub></td>
    <td align="center"><sub>Library</sub></td>
  </tr>
  <tr>
    <td align="center" width="25%"><img src=".github/assets/screenshots/search.jpg" width="100%" alt="Search" /></td>
    <td align="center" width="25%"><img src=".github/assets/screenshots/canvas.jpg" width="100%" alt="Full-Screen Canvas" /></td>
    <td align="center" width="25%"><img src=".github/assets/screenshots/settings.jpg" width="100%" alt="Settings" /></td>
    <td align="center" width="25%"><img src=".github/assets/screenshots/accounts.jpg" width="100%" alt="Service Accounts" /></td>
  </tr>
  <tr>
    <td align="center"><sub>Search</sub></td>
    <td align="center"><sub>Full-Screen Canvas</sub></td>
    <td align="center"><sub>Settings</sub></td>
    <td align="center"><sub>Service Accounts</sub></td>
  </tr>
</table>

</details>

---

## Music Sources

YouTube Music is the only source enabled by default. Additional sources can be enabled anytime in **Settings → Integrations → Sources**.

| Service | Default | Audio & Catalogue | Setup |
| --- | --- | --- | --- |
| **YouTube Music** | Enabled | Full search, library sync, radio, and ad-free playback | Built in; Google sign-in or `cookies.txt` import for personal library |
| **SoundCloud** | Optional (off) | Public search and tracks (Go+ tracks remain restricted) | Enable in **Sources**; optional `client_id` or account sign-in |
| **Yandex Music** | Optional (off) | Catalogue search + 30s previews (full audio requires Yandex Plus) | Enable in **Sources** and sign in with OAuth token |
| **Spotify** *(visuals only)* | Optional (off) | Supplies Canvas video loops only — no audio or search | Sign in or paste `sp_dc` cookie in **Sources** |

Every track clearly displays its confirmed source badge (`YT`, `SC`, or `YM`), and fallback playback only activates for sources you enable.

---

## Lyrics & Translation

- **10 Lyric Providers (customizable priority):** Unison, Better Lyrics, lrc.red (Binimum), LyricsPlus, Paxsenix, Musixmatch, Netease, Kugou, LRCLIB, and Genius.
- **Syllable & Karaoke Timing:** Native Apple TTML word/syllable sync, plus smart letter-level karaoke timing for plain synced lines (preserving connected scripts such as Arabic, CJK, Hebrew, and Thai).
- **AI & On-Device Translation:** Embedded translations or automatic line-by-line translation using free on-device Apple Translation, OpenAI, OpenRouter, Gemini, Claude, or any OpenAI-compatible API.
- **Customization:** Background vocals styling, per-track timing offset, inline search/editing, and shareable lyric cards.

---

## Canvas & Artist Pages

- **Player Canvas:** Full-screen looping video behind the player controls and lyrics. Tapping hides/shows the controls cleanly; falls back to an animated artwork blur mesh when no Canvas is present.
- **Auto & Custom Sources:** Automatically resolves **Spotify Canvas** (when configured in **Settings → Integrations → Sources**) and **Apple Music motion artwork**, or lets you pick a **YouTube music video clip** (with loop start trimming) or a **local video from Photos**.
- **Rich Artist Screens:** Edge-to-edge artist video/portrait with artist-tinted bottom gradient, Apple Music artist wordmarks, Latest Release spotlight, Top Songs, discography carousels, and **Wikipedia-backed biographies** in the **About** sheet.

---

## Playback, Library & Integrations

- **Audio Engine:** Powered by `libmpv` with gapless transitions, AutoMix phrase/key matching, equalizer presets with curve preview, playback speed control, sleep timer, AirPlay, hardware volume bar, and Lock Screen / Dynamic Island controls.
- **SponsorBlock:** Optional skipping of non-music segments inside tracks/music videos.
- **Library & Offline Downloads:** Synced playlists, albums, artists, podcasts, liked songs, multi-select batch actions, and offline track downloads with artwork.
- **Integrations & System Features:**
  - **Siri & Shortcuts** intents (Your Wave, Shuffle Liked Songs, Search, Play Track/Artist)
  - **Home Screen Widgets** (Now Playing Turntable, Quick Picks, Monthly Stats)
  - **Last.fm** & **ListenBrainz** scrobbling
  - **Listen Together** sessions (Metrolist metroserver compatible)
  - **Share Extension & Deep Links** for YouTube, YouTube Music, and Shazam links
  - **Custom App Icons & Themes** (11 color variants, light/dark modes, left-handed tab bar, VoiceOver & Reduce Motion)

---

## Install

Requirements: **iOS 17.0 or later**.

### Download IPA

1. Grab `Cadence-*.ipa` from [Releases](https://github.com/dmtr5140/Cadence/releases) (or download the latest `Cadence-iOS` artifact from **Actions → iPhone Build** and extract the `.ipa` inside).
2. Sideload it using **Feather**, **KravaSign**, **SideStore**, **AltStore**, or **Sideloadly** *(AltStore PAL is not supported)*.
3. Open Cadence and optionally sign in under **Settings → Integrations → Sources → Service Accounts**.

### Build from Source (macOS + Xcode 26+)

An Xcode 26+ toolchain (iOS 26 SDK) is required to compile the `@available(iOS 26, *)` Liquid Glass APIs, while `IPHONEOS_DEPLOYMENT_TARGET = 17.0` ensures the output `.ipa` runs on iOS 17.0 and newer:

```bash
./build_ipa.sh
```

The unsigned/ad-hoc signed package is written to `build/Cadence-3.0.ipa`.

### Discord Rich Presence & GPLv3

Cadence is licensed under **GPLv3**. Because Discord's Social SDK is proprietary, public builds compile Discord presence as a stub (`build_ipa.sh` links no closed-source SDK). If you build privately for personal use only, you may place `discord_partner_sdk.xcframework` under `build/discord/` — do not redistribute binaries containing proprietary SDKs.

---

## Privacy & Account Notice

- **Direct connections only:** Cadence runs no backend server and collects no analytics.
- **External requests:** Track IDs/titles are sent only to services you use (YouTube Music, enabled lyrics providers, SponsorBlock if enabled, Wikipedia for artist bios, and Spotify/Last.fm/ListenBrainz only when configured).
- **Google account notice:** Unofficial YouTube clients can trigger Google security challenges or restrictions — consider testing with a secondary Google account.

---

## Credits & License

Forked from [Woof Music](https://github.com/LaskyWolf/WoofMusic) and [Trop](https://github.com/686udjie/Trop).

- [SwiftyTube](https://github.com/686udjie/SwiftyTube) *(vendored in `Vendor/SwiftyTube` under GPL-3.0)* — InnerTube client and streaming resolution
- [mpv](https://mpv.io) — audio playback engine
- [GRDB](https://github.com/groue/GRDB.swift), [Nuke](https://github.com/kean/Nuke), [Marquee](https://github.com/SwiftUIKit/Marquee)
- [SponsorBlock](https://sponsor.ajay.app) — non-music segment skip timestamps

Licensed under **[GPLv3](LICENSE.txt)**. Not affiliated with or endorsed by Google, YouTube, SoundCloud, Spotify, Apple, or Yandex.
