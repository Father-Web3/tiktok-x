<p align="center"><img src=".github/icon.png" width="128" height="128" alt=""></p>

<h1 align="center">TikTok X</h1>

<p align="center">Two tweaks for TikTok on iPhone that show up together as TikTok X. CleanTok hides the clutter, saves videos without the watermark and keeps more of your data to yourself. MovableDownload takes ads out before they reach your feed and lets you put the download button anywhere.</p>

<p align="center">
  <a href="https://github.com/Father-Web3/tiktok-x/releases/latest"><img src=".github/buttons/download.svg" height="44" alt="Download"></a>
  <a href="https://fatherlab.dev/#/app/tiktok-x"><img src=".github/buttons/feather.svg" height="44" alt="Install with Feather"></a>
  <a href="https://fatherlab.dev"><img src=".github/buttons/website.svg" height="44" alt="fatherlab.dev"></a>
</p>

<p align="center">Version 1.2.5 · for TikTok 47.9.0 · iOS 15 or later · made by <a href="https://fatherlab.dev">Father Lab</a></p>

## What it does

**CleanTok 1.2.2** (called TikTok X in the app)

- **Clean mode.** Hide any button on the video, with a two-finger double-tap or a floating button to switch.
- **Likes and follows.** Choose Normal, Ask first or Never like, and confirm before you follow.
- **Your feed.** Hide ads, skip LIVE, shopping videos and photo posts, or videos by length, and pick a default speed.
- **Downloads.** Save videos without the watermark, photo posts and covers, and download several at once.
- **Privacy.** Third-party analytics blocked, app lock with Face ID, and a clipboard guard.
- **Built to recover.** If something breaks after a TikTok update, CleanTok pauses that feature and shows you which one.

**MovableDownload 1.2**

- **No ads at all.** With Hide ads on, ads are taken out of what TikTok downloads before your feed sees them, so there's no "Ad skipped" screen and no jump. This covers the For You feed, the other feed tabs, the ads TikTok slots in later and the ones between a creator's videos. CleanTok's skip stays as the fallback.
- Drag CleanTok's download button anywhere on the video and it stays there. Tap still saves, and press and hold still opens the menu.
- While you hold for 2x, the button fades out with TikTok's own buttons.

## Install with Feather

1. Get your own copy of **TikTok 47.9.0** as a decrypted IPA. TikTok X is made for this exact version.
2. Download **TikTokX-1.2.5.zip** from [Releases](https://github.com/Father-Web3/tiktok-x/releases/latest) or [fatherlab.dev](https://fatherlab.dev/downloads/TikTokX-1.2.5.zip) and unzip it.
3. In **Feather**, import the IPA, add **CleanTok.dylib** and **MovableDownload.dylib** as tweaks, then sign and install.
4. Open TikTok and **press and hold the Profile tab** at the bottom right to open TikTok X settings. Holding three fingers on the screen works too.

The same steps are on [fatherlab.dev](https://fatherlab.dev/#/app/tiktok-x).

## Source code

This repository holds MovableDownload's source in `movabledownload/`. It finds CleanTok's download
button by what it does (a button whose action is `-[CTFeedActions downloadTapped:]`), so it needs
CleanTok.dylib in the same app. Its ad filter works on the lists TikTok downloads, using TikTok's
own `isAds`, `isSoftAds` and `isAdsOrPseudoAds`; the comments in `MovableDownload.m` list the classes.

CleanTok ships as a built file, `CleanTok.dylib`, in [Releases](https://github.com/Father-Web3/tiktok-x/releases/latest). Its
source code isn't published yet.

```bash
export THEOS=~/theos
make -C movabledownload FINALPACKAGE=1
```

## Contact

Questions, bug reports or ideas: [owner@fatherlab.dev](mailto:owner@fatherlab.dev). You can also open an [issue](https://github.com/Father-Web3/tiktok-x/issues), or join the [Telegram channel](https://t.me/+4e7oSEicu_xmYTdi) for updates and to get in touch.

## License

Copyright (C) 2026 Father Lab. MovableDownload is free software under the
[GNU General Public License v3.0](LICENSE) (GPL-3.0-only): you can use, study, change and share it.
If you share a changed version, it has to stay under GPL-3.0 with its source code and keep the
copyright notices.

`CleanTok.dylib` is free to download and use with TikTok. Its source isn't published yet, so it
isn't covered by the GPL, and all other rights to it are reserved. The Father Lab name and icons
aren't covered by any license; see [NOTICE.md](NOTICE.md), which also has the trademark notes.
