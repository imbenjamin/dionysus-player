# Privacy Policy

**Last updated: December 4, 2026**

Dionysus Player is a client for [Jellyfin](https://jellyfin.org) media
servers. It has no backend of its own: everything the app does happens
either on your device or between your device and the Jellyfin server *you*
configure it to connect to. The development team and contributors behind
Dionysus Player do not operate a server, cannot see your media library,
credentials, or viewing activity, and do not collect any data from you.

## Information We Collect

**We** don't collect anything — there's no Dionysus Player server for data
to be collected *to*. What exists instead:

### Data stored on your device

All of the following stays on your device, in Apple's Keychain or app
storage, and is never sent anywhere except where noted:

- **Account credentials** — your Jellyfin username, password (if your
  account has one and you signed in with it — signing in with Quick Connect
  stores no password at all), and access token, stored in the iOS Keychain.
  On Apple TV, the app keeps these for every account you have signed in
  with, so you can switch between them on the "Who's Watching?" screen
  without signing in again. They are kept separately for each Apple TV user,
  unless you turn off **Follow Apple TV Users** on the Profile screen: they
  are then shared by every user of that Apple TV, and anyone using it can
  open any account signed in there. Turning the setting back on moves only
  the account then in use to the Apple TV user who turned it on, and removes
  the rest of the shared accounts. Both this setting and **Select a User
  Every Relaunch** are stored on the Apple TV as on/off values and nothing
  else.
- **Server address** — the URL of the Jellyfin server you configured.
- **A trusted server certificate** — if you choose to trust a server whose
  security certificate your device can't verify, the app keeps that
  certificate (or, for a certificate that is only valid for a different
  address, the names it carries) with the server address, so it can tell
  that server from an impostor later. It is public information, not a
  secret, and it is used only to decide whether to accept your server's
  connection. It never leaves your device.
- **A copy of your session for the Top Shelf (Apple TV)** — your server
  address, user ID, access token and device identifier, kept in the Apple
  TV's Keychain where every user of that Apple TV can reach it (with the
  trusted certificate above, if any), so the Top
  Shelf can show your Continue Watching, Next Up and recently added titles,
  fetched from your own server. The Top Shelf shows whoever used Dionysus
  last; signing out deletes the copy.
- **A random device identifier** — a UUID generated once on first launch,
  used only to identify this app installation to your Jellyfin server (the
  standard way Jellyfin/Emby clients identify themselves). It is not
  Apple's advertising identifier (IDFA) or vendor identifier, isn't linked
  to your Apple ID, and is never sent anywhere except to your own server.
- **Playback preferences** — your chosen audio/subtitle tracks, media
  version selections, download settings, and recent search history, scoped
  to your Jellyfin account and never sent to the server.
- **Audio offset** — the lip-sync correction you set, overall and for
  individual titles (by their Jellyfin item ID), in milliseconds. It belongs
  to the device rather than your account: on Apple TV it is kept in the
  Keychain every user of that Apple TV shares. Never sent to the server.
- **Downloaded content** — video, subtitles, subtitle fonts, and artwork you
  choose to download for offline playback, stored in the app's local storage
  and excluded from iCloud/iTunes backups.

### Data sent to your Jellyfin server

The app communicates with the Jellyfin server you configure — and, apart
from trailers (below), only that server — to sign in, browse and search your library, request and
report on playback, and download media for offline viewing. This includes
your credentials (to authenticate), the device identifier above (standard
client identification), and playback progress (so "continue watching" and
"next up" work). This is data flowing to a server *you* control, not to
the Dionysus Player development team or contributors.

### Finding a server on your network

When you reach the **Find Your Server** step of setup (after tapping **Get
Started**), and again whenever you tap **Scan Again**, the app sends a short
discovery message ("who is JellyfinServer?", Jellyfin's standard discovery
protocol) to each device on your current Wi-Fi network, and lists any Jellyfin
server that replies with its name and address. To show which version of
Jellyfin each of those servers runs, it then asks each server that replied for
its public system information — the same unauthenticated request any Jellyfin
app makes before signing in. None of this contains anything about you or your
device, nothing is stored from devices that don't reply, and it only happens
during setup, never once you're signed in. iOS asks for your permission to
access the local network the first time the app scans; you can decline and
enter your server's address instead.

### Signing in

Before you sign in, the app asks your server for the users it shows on its
login screen (names and profile pictures — the same list Jellyfin's own web
page shows, and one your server's administrator controls), and for the
server's login-screen branding (its disclaimer text and background image, if
it has them). These come from your server and are only displayed; nothing is
sent in return, and none of it is stored.

### Trailers

When your server lists a YouTube trailer for a title, the title's page
shows a still from that video, which the app loads from YouTube's image
server (`i.ytimg.com`) as the page appears. Like any web request, this
tells Google your IP address and which video's still was asked for; it
carries nothing else about you, your account or your server. Choosing the
trailer asks first, then opens it in the YouTube app or your browser,
where YouTube's own privacy policy applies. A trailer stored on your
server plays from your server, and involves nothing else.

### People

A person's page can link to their IMDb and TMDB pages, when your server
lists them. Nothing is sent to either site until you tap one; the page then
opens in your browser, where that site's own privacy policy applies.

## What We Don't Collect

Dionysus Player contains no analytics, crash reporting, telemetry, or
advertising software of any kind. It does not use Apple's advertising
identifier or any cross-app tracking. It does not request access to your
camera, microphone, location, contacts, photo library, or health data —
it doesn't use any of those on iOS at all. The only device permission it
requests is local-network access, used solely to discover a Jellyfin
server on your Wi-Fi network.

## Third-Party Components

Dionysus Player's playback is built on [AetherEngine](https://github.com/superuser404notfound/AetherEngine)
and its own dependencies (FFmpegBuild, LibDovi, LibTrueHD), which decode
and play media on-device. We have no indication that these components make
network connections of their own beyond what Dionysus Player itself
directs (streaming or downloading from your configured server), but as
with any third-party software, we can't audit their internals directly.
The app also uses [SwiftUI-Shimmer](https://github.com/markiv/SwiftUI-Shimmer),
a small open-source loading-animation effect with no network access of its
own, and [swift-ass-renderer](https://github.com/mihai8804858/swift-ass-renderer)
with [swift-libass](https://github.com/mihai8804858/swift-libass), which draw
styled subtitles on-device using libass. These render subtitle text the app
has already fetched from your server; they make no network connections and
read no data beyond the subtitle track and the fonts that go with it —
whether those are embedded in the file being played or fetched from your
server alongside it. Apple's
[swift-asn1](https://github.com/apple/swift-asn1) reads the names in the
security certificate your server presents, on-device, so the app can show
who it was issued to before you choose to trust it; it makes no network
connections and collects nothing. See the in-app **License** screen
(Profile → License) for the full set of licenses involved.

## Data Retention & Deletion

There is no Dionysus Player account to delete, because there is no
Dionysus Player account — your account belongs to your Jellyfin server.
Within the app:

- **Sign Out** removes your stored credentials from the Keychain. On Apple
  TV, Profile's **Sign Out** also forgets the account, removing its stored
  credentials from "Who's Watching?". **Switch User** signs you out but
  keeps the account there; hold Select on it and choose **Forget This
  Account** to remove its stored credentials.
- **Change Server** does that and also forgets the configured server
  address and any certificate you trusted for it. On Apple TV it removes the accounts remembered for the current
  Apple TV user (or the shared ones, with Follow Apple TV Users off);
  accounts remembered for other Apple TV users stay in their keychains,
  unused, since they belong to the old server.
- Neither clears downloaded content, saved preferences, or the random
  device identifier described above — those persist until you delete
  downloads individually, or delete the app entirely, which removes
  everything the app has stored on your device.

## Children's Privacy

Dionysus Player is not directed at children and does not knowingly collect
information from children — as above, it doesn't collect information from
anyone, of any age.

## Changes to This Policy

This policy is maintained in the open-source repository alongside the
app's source code and license, and will be updated there if the app's data
practices ever change. The date at the top of this document reflects the
last revision.

## Contact

Questions about this policy or how the app handles data can be sent to
**dionysusplayerteam@gmail.com**, or raised as an issue on the
[GitHub repository](https://github.com/imbenjamin/dionysus-player).
