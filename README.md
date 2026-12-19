<div align="center">

<img src="docs/glasstube-logo.png" width="220" alt="GlassTube logo"/>

# GlassTube

**A YouTube client for Apple TV with a cinema-style Home, built for the Siri Remote.**<br/>
No ads. SponsorBlock and DeArrow built in. Up to 4K. Apple's own player. Now also on iPhone (preview).

[![tvOS 26.6+](https://img.shields.io/badge/tvOS-26.6%2B-black?logo=apple)](#install)
[![iOS 26+ preview](https://img.shields.io/badge/iOS-26%2B%20preview-black?logo=apple)](#on-iphone-preview)
[![License: GPL-3.0](https://img.shields.io/badge/license-GPL--3.0-blue)](LICENSE)
[![Fork of SmartTube](https://img.shields.io/badge/fork%20of-Lacrowx%2Fsmarttube--tvos-7b3f98)](https://github.com/Lacrowx/smarttube-tvos)

[Features](#features) · [Screenshots](#screenshots) · [iPhone](#on-iphone-preview) · [Install](#install) · [Changelog](CHANGELOG.md) · [Credits](#credits)

<img src="docs/screenshots/glasstube-home.jpg" alt="GlassTube's Home: a featured video fills the screen, with its title, facts, Play and Channel buttons and page dots"/>

</div>

> [!NOTE]
> GlassTube is a fork of [SmartTube for Apple TV](https://github.com/Lacrowx/smarttube-tvos) by
> Lacrowx, under the [GPL-3.0](LICENSE). Playback, the YouTube account, SponsorBlock and DeArrow are
> the original project's work; GlassTube changes the look of the app and a few things around it
> (see [What GlassTube changes](#what-glasstube-changes)).

## What GlassTube changes

- **A Home like a cinema app.** The featured video fills the screen, with its title, facts and
  summary, and Play, Channel and Watch Later under them. Left and Right turn the pages, the dots
  fill until the next one, and the artwork follows the focus down into the rows.
- **A dark look.** A near-black background, a red accent kept for small details (New and Live
  badges, progress), neutral glass buttons that turn white when focused, rounded cards.
- **Errors you can see.** When YouTube doesn't take an action (Not Interested, Don't Recommend
  Channel, Watch Later), a notice says so in the corner. A Home row that fails to load shows
  **Try Again** instead of disappearing.
- **In your language.** Dates ("il y a 2 jours"), view counts, the Library and the new screens
  follow the Apple TV's language.
- **No in-app updater.** It would install the original app over GlassTube, so it is gone, and the
  app no longer contacts GitHub.
- **Tidier code.** One JSON search helper for the InnerTube parsers instead of 16 hand-written
  ones, and the player view split into smaller files.

## Features

Everything SmartTube for Apple TV does:

- **Apple's native player.** The tvOS transport bar, chapters, captions and audio menus, and every
  Siri Remote gesture you already know.
- **Up to 4K.** VP9 and HDR, a quality menu, and a display mode that matches each video's frame
  rate and HDR.
- **SponsorBlock.** Skip, show a Skip button or do nothing, for each category.
- **DeArrow.** Community titles instead of clickbait, and community thumbnails if you want them.
- **End cards and Up Next.** The creator's suggestions appear in a corner at the end of a video,
  and a countdown leads into the next one.
- **Your YouTube account.** Subscriptions, history, playlists, likes and Watch Later. You sign in
  with a code on your phone, or use the app without an account.
- **No tracking.** No analytics and no crash reports. The app talks only to YouTube, SponsorBlock
  and DeArrow (when turned on) ([privacy policy](PRIVACY_POLICY.md)).

<details>
<summary><b>Full feature list</b></summary>

### Player
- Quality, playback speed, captions and audio tracks in the transport bar. Speed is remembered per
  channel, the caption track across videos
- Like, dislike, subscribe, and save to Watch Later or a playlist without leaving the video
- Related videos and the description one swipe down; comments with replies in a panel beside the
  video
- Audio-only mode, sleep timer, loop, shuffle and autoplay
- Optionally, Up on the remote jumps to the next chapter
- Stats for Nerds with the video ID, codec, resolution and bitrate

### Home, search and library
- The billboard, then rows you can turn on or off: Continue Watching, New from Subscriptions,
  Recommended, Shorts and Playlists
- Library with subscriptions, history, playlists and channels
- Native tvOS search with suggestions and filters
- Long-press a video to open its channel, subscribe, play it next, add it to the queue or save it
- Don't Recommend Channel hides a channel from Home, Subscriptions and Search
- Hide Shorts, live Shorts and premieres

### SponsorBlock and DeArrow
- An action per category, a minimum segment length and excluded channels
- Lookups send only part of a hash, not the video ID. DeArrow thumbnails are the exception, so they
  are a separate setting, off by default

### Settings
- Playback Check shows what is wrong when videos don't play, or play below 4K
- Parental controls: a PIN for Settings
- Theme, accent color and thumbnail size
- A default quality, video codec and audio language

</details>

## Screenshots

<table>
  <tr>
    <td width="50%"><img src="docs/screenshots/glasstube-rows.jpg" alt="Home rows under the billboard, the focused video's artwork behind them"/><br/><sub><b>Home rows</b>: the focused video's artwork behind the cards</sub></td>
    <td width="50%"><img src="docs/screenshots/glasstube-settings.jpg" alt="Settings"/><br/><sub><b>Settings</b>: account, Home, player, SponsorBlock and DeArrow</sub></td>
  </tr>
  <tr>
    <td><img src="docs/screenshots/player.jpg" alt="The player with SponsorBlock segments in the progress bar"/><br/><sub><b>Player</b>: Apple's transport bar with SponsorBlock segments</sub></td>
    <td><img src="docs/screenshots/related.jpg" alt="Related videos in the player"/><br/><sub><b>Related</b>: more videos, one swipe down in the player</sub></td>
  </tr>
  <tr>
    <td><img src="docs/screenshots/end-cards.jpg" alt="A creator's end card in the corner of the player"/><br/><sub><b>End cards</b>: the creator's suggestions at the end of a video</sub></td>
    <td><img src="docs/screenshots/channel.jpg" alt="Channel page"/><br/><sub><b>Channels</b>: videos and Shorts, with a SponsorBlock switch per channel</sub></td>
  </tr>
</table>

<sub>The player, related, end-card and channel screenshots come from SmartTube for Apple TV, whose
player GlassTube keeps unchanged.</sub>

## On iPhone (preview)

<table>
  <tr>
    <td width="50%"><img src="docs/screenshots/iphone-home.jpg" alt="GlassTube on iPhone: Home with the featured video, a row of Shorts and the recommended videos"/><br/><sub><b>Home</b>: the featured video, then the rows, Shorts in portrait</sub></td>
    <td width="50%"><img src="docs/screenshots/iphone-player.jpg" alt="GlassTube on iPhone: a video playing, its title, channel, actions and description, and Up Next under it"/><br/><sub><b>Player</b>: Apple's controls, then the actions, the description and Up Next</sub></td>
  </tr>
</table>

The iPhone app has the Apple TV app's screens, laid out for a phone, on the same playback engine
(GlassTubeKit): the same stream choice and fallbacks, SponsorBlock, DeArrow and history. The same
app runs on iPad, in any orientation and any window size: a sidebar, grids that add columns as the
window widens, Settings beside its pages, several windows, and keyboard shortcuts (⌘1–⌘4, ⌘F, ⌘R).

- **Home**: the featured video, the rows (each opens in full), Shorts in a swipeable player.
- **Search**: suggestions, recent searches and the filters (sort, date, type, length).
- **Library**: subscriptions (or the channels you follow, signed out), history, playlists, the
  Current Queue and channels.
- **Channels** and **playlists**, and a long press on any video for its menu: channel, Watch
  Later, playlists, queue, share, Not Interested, Don't Recommend Channel.
- **Player**: Apple's controls (AirPlay, Picture in Picture, speed), likes, subscribe, save,
  comments, chapters, quality, captions, audio language, sleep timer, SponsorBlock's skip
  button and Up Next.
- **Settings**: the account (Google sign-in with a code, as on the TV), Home & Feeds, Player,
  SponsorBlock & DeArrow, Interface, Playback Check.

A video goes on playing, sound only, in the background and on the lock screen (Settings ›
Player › Play in Background). The app is in English and French.

To run it, open `GlassTube.xcworkspace` in Xcode and pick the **GlassTube** scheme, set your team
and a bundle identifier of your own under **Signing & Capabilities**, then run it on your iPhone. From the
command line, `just build-phone` builds it for the simulator.

## Install

You need an Apple TV with **tvOS 26.6 or later**, a Mac with **Xcode 26.6 or later**, and an Apple
ID; a free one is enough. 4K needs an Apple TV 4K. GlassTube is not in the App Store and has no
prebuilt releases, so you build and install it yourself.

1. Clone the repository and open the workspace:
   ```bash
   git clone https://github.com/Radiomyme/GlassTube
   cd GlassTube
   open GlassTube.xcworkspace
   ```
2. In Xcode, add your Apple ID under **Settings → Accounts**.
3. Select the **GlassTube tvOS** target → **Signing & Capabilities**, keep "Automatically manage
   signing" on, pick your team, and set a **Bundle Identifier** of your own (e.g.
   `com.yourname.glasstube`).
4. Pair your Apple TV with Xcode (**Window → Devices and Simulators**), pick it as the run
   destination and press Run.

With a free account, you have to install the app again every 7 days.

## Build and project layout

The workspace has one scheme per app: **GlassTube tvOS** for Apple TV and **GlassTube** for
iPhone. From the command line,
`just build-tvos` builds it for the simulator without signing (`just build-phone` the iPhone app),
and `just ci` runs the checks and unit tests. Run `just` to list all commands; [AGENTS.md](AGENTS.md) has the project's rules.

```
GlassTubeCore/          Swift package: models, InnerTube API, SponsorBlock, DeArrow, stores
GlassTubeKit/           Swift package: playback, view models and services, for tvOS and iOS
GlassTubeTV/            Swift package: the tvOS views, on top of GlassTubeKit
GlassTubeApp/           Xcode project: the tvOS app ("GlassTube tvOS") and its UI tests
GlassTube.xcworkspace/  Xcode workspace: the tvOS app, the iPhone app and the packages
GlassTubePhone.swiftpm/ App package: the iPhone app (preview), on top of GlassTubeKit
```

The folders and modules are named GlassTube (they were SmartTube upstream); git follows the
renames, so changes from the original project still merge:

```bash
git remote add upstream https://github.com/Lacrowx/smarttube-tvos.git
git pull upstream main
```

## Credits

- [**SmartTube for Apple TV**](https://github.com/Lacrowx/smarttube-tvos) by Lacrowx and
  contributors: the app GlassTube is forked from, and almost all of its code.
- [**SmartTubeIOS**](https://github.com/milika/SmartTubeIOS) by Milika Delic and contributors, which
  SmartTube for Apple TV was forked from.
- [**SmartTube**](https://github.com/yuliskov/SmartTube) by Yurii Liskov and contributors: the
  original Android TV app.
- [SponsorBlock](https://sponsor.ajay.app) and [DeArrow](https://dearrow.ajay.app) for their
  community APIs.
- The Home design follows Popcorn Time's billboard.

GlassTube is not affiliated with or endorsed by YouTube, Google, or the authors above. The videos
in the screenshots belong to their creators.

## License

[GPL-3.0](LICENSE). GlassTube is a modified version of SmartTube for Apple TV; see [NOTICE](NOTICE).
