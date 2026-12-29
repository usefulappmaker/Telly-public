# Telly fork

Telly derives from Beeb-public, based on local Beeb version 0.10.2 (build 23). Original source: https://github.com/usefulappmaker/Beeb-public . The following upstream notices are retained. No viwX code has been imported.

# Attribution and licence

Beeb is an independent, unofficial tvOS client. It is not produced or endorsed by the BBC.

The stream-discovery implementation is adapted from get_iplayer 3.36, copyright (C) 2008–2010 Phil Lewis and 2010– get_iplayer contributors:
https://github.com/get-iplayer/get_iplayer/tree/v3.36

In particular, the media-selector requests, same-host playlist query propagation, and Full HD candidate selection are based on that implementation. Beeb is distributed under GPL-3.0-or-later; the full licence is in LICENSE.txt. The original Perl runtime is not embedded. BBC programme images and video are retrieved from BBC services at runtime and are not bundled.

The client-certificate selector flow follows TwinVine and its iP service (service version 1.0.3, author stabbedbybrick) in the user's supplied local checkout. The native Swift DASH-to-HLS bridge and one-time setup helper are implemented in this project. TwinVine source is distributed under GPL; Beeb remains GPL-3.0-or-later.

No client certificate, private key, DRM key, BBC account credential or signed stream URL is bundled. One-time setup imports the installer's existing TwinVine client identity into the app's device Keychain. The import package and metadata are retained in device-only Keychain storage; compatibility preference keys also retain the fingerprint and configured User-Agent. Stream URLs and media fragments are used transiently in memory for playback. BBC service changes can affect this unofficial client.

Continue Watching records are stored locally in app preferences. They contain programme/episode metadata and playback positions, not media files or signed stream URLs.

BBC episodes show their television broadcast date, read from the BBC's public programme pages (https://www.bbc.co.uk/programmes); where those have none, the iPlayer release date. Programme years, and first-shown dates that a broadcaster does not supply, come from TVmaze (https://www.tvmaze.com), licensed CC BY-SA 4.0. They are requested at runtime, kept on the device, and not bundled. So are its posters, which the Apple TV home screen shows for programmes whose broadcaster has none.

The day and time of a programme's next episode comes from the TV guide on Freeview's website (https://www.freeview.co.uk/tv-guide), an unofficial source that may change, with TVmaze and Channel 4's own date where the guide has nothing.

The following parts were adapted from NuvioTVOS and changed for Telly in December 2026. The way the Top Shelf's rows share the space, and finding the App Group in a re-signed app's provisioning profile are adapted from NuvioTVOS (https://github.com/bobsupra/NuvioTVOS), distributed under GPL-3.0.

The programme page's large episode cards and series buttons, and the way its episode row is scrolled to an episode, are adapted from NuvioTVOS (https://github.com/bobsupra/NuvioTVOS, its tvOS details screen), distributed under GPL-3.0. No NuvioTVOS artwork or branding is included. The date labels and card layouts also follow design ideas from NuvioTV (https://github.com/NuvioMedia/NuvioTV), without its code.
