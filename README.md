<p align="center"><img src="docs/assets/telly-logo.png" alt="Telly" width="260"></p>

# Telly

**BBC, ITV, Channel 4, Channel 5 and U all in one app for Apple TV.**

Telly is an independent, open-source **tvOS 17+** app for discovering and watching UK television. Similar to Freeview, you can browse shared categories, search across five catalogues, watch live channels and continue a series without switching apps. The interface is built for Apple TV: a frosted-glass top bar with icon tabs, a full-screen featured programme on Home, and cards that lift on focus.

![Telly feature banner](docs/assets/telly-feature-banner.png)

**Public preview: 0.9.0, build 41.** Download the [source ZIP](https://github.com/usefulappmaker/Telly-public/releases/download/v0.9.0/Telly-0.9.0-public-source.zip) or [prebuilt unsigned IPA](https://github.com/usefulappmaker/Telly-public/releases/download/v0.9.0/Telly-0.9.0-public-unsigned.ipa) from [GitHub Releases](https://github.com/usefulappmaker/Telly-public/releases/tag/v0.9.0). Both require your own Apple signing and provisioning. There is no App Store or TestFlight release.

[Install with Xcode](INSTALL.md) · [Sign the unsigned IPA](INSTALL-IPA.md) · [Feature and quality notes](docs/FEATURES.md) · [Release notes](CHANGELOG.md)

## Five networks, one library

- **Featured:** highlights from the BBC, ITV, Channel 4, Channel 5 and U.
- **Browse together:** shared categories across providers. Films, Comedy, Drama, Entertainment and more live in one place.
- **Search:** programme title and synopsis search across the catalogues, using the Apple TV keyboard and supported iPhone keyboard/dictation.
- **Saved programmes:** save a whole show, or just one episode, across any supported network and open it later. Press and hold one in Saved to remove it.
- **Continue Watching:** locally saved progress, resume/start-over actions, and the next available episode after completion.
- **Episode navigation:** a programme page opens on its title and description with **Play** ready, which resumes a part-watched episode or plays the next one. Press down for the series buttons and a row of large episode cards, each with its description. It opens on the series you are part-way through, otherwise the latest. Episodes are listed first to last, but soaps, and programmes with a series of 15 or more episodes (Gogglebox, Love Island), list the newest first; Settings → Watching changes that number, or applies it to every programme or none. Long runs without series (Panorama, Question Time), and programmes whose series are out of order by date, are grouped by year instead, newest first.
- **One press plays:** pressing an episode, on its programme's page or in Saved, plays it straight away. Press and hold for Play from the start, Mark as watched, Save episode and Full description.
- **Automatic next episode:** at the actual end of an episode, a 15-second countdown offers **Cancel** and **Play now**. Autoplay uses the next known available episode in chronological order and stops when no successor is known.
- **Profiles and kids mode:** a separate Continue Watching and Saved list per person, an optional kids profile limited to CBBC and CBeebies with a PIN, and optional household sync across your Apple TVs.
- **Choose your networks:** Settings → Networks turns any broadcaster on or off, hiding it from Home, Browse, Search, Channels, the guide and the Top Shelf (kids profiles excepted; the last network stays on).

BBC and ITV standard network category/View all pages offer **Date | A-Z**, with a remembered shared choice. Mixed-network category pages have no sort control. Channel 4, Channel 5, U and the 4K UHD category use alphabetical ordering without a toggle. Date uses genuine known broadcast/release metadata, with undated titles alphabetically last; BBC also requests recent-first listing pages. Metadata dates are cached when opening programmes. Availability-window, artwork-update and cache-refresh timestamps are not used as broadcast dates.

## Live television

- BBC, ITV, Channel 4 and Channel 5 streams share a **Freeview-style ordering**: BBC One, BBC Two, ITV1, Channel 4, Channel 5, then the other supported channels.
- Separate **ITV themed** and **Channel 5 themed** offer FAST channels (e.g. The Chase). The current metadata snapshot contains 65 live channel listings; availability and themed-channel names can change.
- **Network filters** and current-programme artwork where supplied.
- **Top Shelf:** place Telly in the Apple TV home screen's top row for poster cards, marked with their channel, from Continue Watching, Saved and featured programmes. Settings → ATV Top Shelf turns each of those on or off, reorders them, picks which broadcasters Featured draws on and how many programmes appear (5 to 25), or switches to direct-launch channel cards, using matching ordered sections and Channel 5 support. Top Shelf uses native text section titles.
- **BBC regions:** choose among 16 BBC One regions and three BBC Two feeds. Top Shelf starts the selected region; its schedule artwork follows the default feed.
- **BBC Red Button streams:** Red Button and event-dependent Red Button UHD streams, with Cancel/Back and an error that preserves the current stream when an additional feed is unavailable.

## Native playback

- Apple's AVPlayer/AVKit controls, programme Info, artwork, synopsis, date, runtime and guidance where supplied.
- On-demand playback-speed choices from 0.5× to 2×; live streams retain normal speed.
- Native subtitles on compatible feeds, including BBC live subtitles. Availability differs by provider, programme and stream.
- BBC intro/recap skipping when timings match the playing version.
- Received-picture quality badges: **4K, FHD, HD or SD** (where available).
- Telly's blue/red/green wordmark colours carry meaning — blue for what's selected or on now, green for watched and on-demand, red for the logo and live badges. Programme-page and Continue Watching preparation pulse the header logo; playback loading uses matching bars. Reduce Motion is respected.

## Networks and quality

| Provider | Catalogue/catch-up | Live | Current quality position |
|---|---|---|---|
| BBC | Yes | Yes | HD; compatible catch-up and event streams can reach 4K HLG HDR with optional UHD setup and suitable hardware/content. |
| ITV | Yes | Standard and themed channels | FHD confirmed on physical Apple TV; the supplied stream and programme still determine quality. |
| Channel 4 | Yes | Yes | Catch-up requests HD-capable FairPlay streams where available; resolution varies by programme. Live quality remains provider-dependent. |
| Channel 5 | Yes | Standard and themed channels | FHD confirmed for supported streams. Some programmes remain SD. |
| U | Yes | N/A | FHD catch-up confirmed on  Apple TV. |

These are observed capabilities, not a guarantee for every programme. Regional restrictions, provider accounts, rights windows, subscription restrictions and service availability still apply.

**Current status:** Channel 5 live and catch-up playback is failing after a provider request-signing change (HTTP 403); the other networks are unaffected. See the [changelog](CHANGELOG.md).

## Accounts and data

ITV live playback, Channel 5 and U can request account linking through an on-screen QR/code flow; you may wish to use a dummy account for registration. Complete sign-in on the provider's website with your own account.

Account sessions and optional UHD identity are kept in device Keychain storage. Bookmarks, watch progress and catalogue caches stay locally. Optional household sync (Apple TVs on the same iCloud account) can share saved programmes and watched marks across devices; without it, everything stays on the device. Telly contacts broadcaster services and artwork hosts, and looks up programme titles on [TVmaze](https://www.tvmaze.com) for series years, episode dates and any first-shown dates a broadcaster doesn't supply. It reads the TV guide on Freeview's website for next-episode times, without sending any programme title; this is not an offline catalogue.

Ordinary supported playback runs on Apple TV without a separate computer/server after installation. Optional **Settings → Watching → 4K UHD** runs its TwinVine configuration setup on Apple TV; it is not needed for ordinary HD playback. A Mac/Xcode or compatible signing setup is still needed to install the app.

## Build and install

Open **Telly.xcodeproj**, choose your own signing team for **Telly** and **TellyTopShelf**, and set **TELLY_APP_BUNDLE_IDENTIFIER** to a unique identifier. The public default is `com.example.Telly`; no developer team is selected. Pair your Apple TV with Xcode, select the Telly scheme and run. See [INSTALL.md](INSTALL.md) for details.

For the prebuilt **Telly-0.9.0-public-unsigned.ipa**, sign both the app and embedded Top Shelf extension using your own tvOS provisioning before installation. See [INSTALL-IPA.md](INSTALL-IPA.md). Do not try to install an unsigned IPA directly.

## Development and attribution

[Build/test instructions](DEVELOPMENT.md) · [Validation scope](VALIDATION.md) · [Release boundary](PUBLIC-RELEASE.md) · [Report a problem](.github/ISSUE_TEMPLATE/bug_report.md)

Telly derives from [Beeb-public](https://github.com/usefulappmaker/Beeb-public). It is licensed under **[GPL-3.0-or-later](LICENSE.txt)**. BBC discovery adapts get_iplayer, and optional UHD setup follows TwinVine's iP service. See [NOTICE.md](NOTICE.md).

Telly is unofficial and is not produced, sponsored or endorsed by the BBC, ITV, Channel 4, Channel 5 or UKTV. Their names, logos, programme images and video belong to their respective owners. No broadcaster app binaries, personal account sessions, developer signing material or media decryption keys are included.
