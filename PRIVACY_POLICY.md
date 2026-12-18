# Privacy Policy

Last updated: December 18, 2026

This policy covers **GlassTube** ("the app"), an open-source fork of
[SmartTube for Apple TV](https://github.com/Lacrowx/smarttube-tvos), published at
[github.com/Radiomyme/GlassTube](https://github.com/Radiomyme/GlassTube).

## Summary

The project does not collect, receive, or store any data about you. The app has no analytics, no
crash reporting, no advertising identifiers and no tracking of any kind. There is no server run by
this project.

## What stays on your device

Your settings, watch positions and other app data are stored on your Apple TV or iPhone only.
This includes, whether or not you sign in:

- your watch history on this device;
- the watch and listening time statistics behind Recap;
- your likes and dislikes as kept on the device (signed out, they are kept only there) and your
  Not Interested choices;
- the genres the app learns for the channels you watch, from which it builds your suggestions.

The app never sends these local records anywhere: not to this project, not to YouTube or Google,
not to Apple. If you sign in, your likes, dislikes, Not Interested choices and watches also go to
your YouTube account, as described below. Each device keeps its own copy; nothing is synced
between devices. To fill the "For You" and "Because you watch" rows, the app asks YouTube for the
videos related to a few videos you watched, the same request it makes when you open a video; the
ranking happens on the device.

On an iPhone with Apple Intelligence, the Recap texts, the "Because you watch" lines and the
channel genres are written by Apple's on-device model. They are generated on the iPhone itself,
never in the cloud. You can turn this off in Settings › Personalization. Apple TV writes these
texts from built-in templates.

When Watch History is off, nothing is added to the watch history or Recap and no channel genres
are learned. Likes, dislikes and Not Interested choices you make are still kept on the device, and
suggestions use them again when Watch History is back on. "Erase Recap and Taste Data" in
Settings › Personalization deletes the Recap statistics, local likes and dislikes, Not Interested
choices and learned genres. "Clear Watch History on This Device" deletes the watch history only.
Deleting the app deletes all of it.

## Services the app talks to directly

To work, the app connects from your device straight to these third-party services. Their own
privacy policies apply to those connections:

- **YouTube / Google** (youtube.com, youtubei.googleapis.com, googlevideo.com, ytimg.com and
  accounts/OAuth endpoints): to load feeds, search, thumbnails and video streams, and, if you sign
  in, to sync your history, likes and subscriptions with your YouTube account. See
  [Google's Privacy Policy](https://policies.google.com/privacy).
- **SponsorBlock** (sponsor.ajay.app): while SponsorBlock is turned on in Settings, for the video
  you play and the one set to play next, the app sends the first characters of a hash of the
  video ID to fetch skip segments.
- **DeArrow** (sponsor.ajay.app, dearrow-thumb.ajay.app): only when DeArrow is turned on in
  Settings (it is off by default), the app sends the first characters of a hash of each video ID
  to fetch community titles. Only if you also turn on DeArrow Thumbnails (off by default) does it
  send the video ID itself, to fetch community thumbnails. SponsorBlock and DeArrow share the
  [SponsorBlock privacy policy](https://gist.github.com/ajayyy/aa9f8ded2b573d4f73a3ffa0ef74f796).

If you sign in, the app stores the access token it receives from Google on the device so you stay
signed in. You can sign out in Settings at any time.

## Children

The app is not directed at children under 16 and collects no data from anyone.

## Changes

Changes to this policy are published in this file in the repository, with a new "Last updated"
date.

## Contact

Open an issue at [github.com/Radiomyme/GlassTube/issues](https://github.com/Radiomyme/GlassTube/issues).
