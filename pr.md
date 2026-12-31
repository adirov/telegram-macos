<!-- claude-projects-attribution: {"github_login":"adirov"} -->
_Requested by **Emil** · [project thread](https://claude.ai/code/project/chan_015BEEsV8deYfTy3WB3dZN9b?thread=cmsg_015BEEsV8deYfTy3WB3dZN9bLuSZh4TCCSgbqxSE1xuS4t)_

## Key change

The carousel of the Premium Stickers page plays its stickers and their effects itself, as registered Loom frames. Swift only registers the files. PremiumUI no longer depends on InlineStickerLayer.

## Reason

#7542. `PremiumFeaturePages` built an `InlineStickerItemLayer` for each sticker and a `LoomStickerEffectLayer` for each effect. Now it registers both with the frame source, as 26422694ec does for the gifts of QR Studio, and the page says what plays.

Two parts go further than the claim, both needed to drop the dependency:

- **Effects over the stickers.** Their layer is in InlineStickerLayer too, so the dependency goes only together with them. They use `EmojiFrames.registerEffect` from #9398.
- **PremiumStickerCarousel, version 2 of its contract.** It counted the stickers and named Swift layers by index. Now it takes the sources of the stickers and the effects that play, and it reports when an effect has ended (`stickerEffectEnded`), so that the page can remove it.

Swift: 14 lines added, 20 removed, counted with Package.swift.

## Architecture

- **Shared part:** `premium.features.loom` decides which effect plays: the one of the sticker that becomes the selected one, also when the page opens. It goes with its last picture, when it fails to load or when its sticker leaves the view. The files are registered with `EmojiFrames`, which stays as it is.
- **Platform step:** none.
- **Other systems:** Linux and Windows run the same code. On the Mac Loom's own renderer plays `frames:`.
- **Run on:** Linux x86_64. Not built or run on Windows and on the Mac.

## Screenshot/video result (before/after)

### Before

Left half of `carousel-before-after.mp4`, upper rows of `day.png` and `night.png` (scale 200 %)

### After

Right half of `carousel-before-after.mp4`, lower rows of `day.png` and `night.png`. The carousel with Power Saving Mode on is in `power-saving-on.png`, with the Monochrome setting in `monochrome.png` (before above, after below).

The look stays the same, except with Reduce Motion on the Mac:

- **While a sticker loads** nothing is shown in its place, as before. Loom frames usually show an outline then. The old carousel had switched it off, so these are registered without one.
- **Power Saving Mode** doesn't stop the carousel, as before.
- **The Monochrome setting** of the Dictator theme also takes the colours out of the stickers and effects, as before.
- **Reduce Motion, a visible change on the Mac:** with this system setting on, Loom's layer for the Mac (`FramesLayer.swift`) holds every `frames:` loop on its first picture. So the stickers stand still there and only the effects play. The old code didn't look at the setting and kept the stickers moving. The gifts of QR Studio and the stickers of the avatar constructor, which moved to Loom frames before, also stand still with this setting. I read this in the code and didn't see it on a Mac. On Linux and Windows Loom doesn't pass the setting on to these pictures: on Linux, with animations switched off for the desktop, the stickers kept moving before and after.
- **Pictures a second:** the stickers play at 30 a second, the limit they had. The effects had a limit of 60 and now play at 30 too. At a scale of 200 % an effect is 572 pixels wide, and Loom fetches pictures of that size one at a time. With 60 a second they came too late on a machine without a graphics card, and the effect stood on its first picture. A repair of that is being prepared for TelegramMessenger/Loom#4622. Once it is in the app's Loom the limit can go.

Per cent of one core for the app and its helpers, and private memory. Release, a machine with 4 cores and no graphics card, three runs of 6 s each:

| | Before | After |
|---|---|---|
| Scale 100 %, at rest | 61, 67, 71 | 58, 62, 60 |
| Scale 100 %, scrolling | 93, 103, 110 | 82, 81, 82 |
| Scale 100 %, at rest after scrolling | 62, 66, 75 | 61, 62, 61 |
| Scale 200 %, at rest | 132, 133, 128 | 150, 147, 143 |
| Scale 200 %, scrolling | 186, 191, 194 | 163, 162, 164 |
| Scale 200 %, at rest after scrolling | 134, 139, 127 | 144, 147, 141 |
| Memory after scrolling, 100 %, MB | 401, 397, 397 | 392, 397, 389 |
| Memory after scrolling, 200 %, MB | 499, 528, 509 | 442, 444, 423 |
| Different pictures in the first 5 s, 200 % | 149 | 147 |

**At 200 % the carousel at rest takes about 12 % more processor time than before.** The old layer kept its drawn pictures, Loom keeps a loop only up to 64 MB for all pictures together and draws larger ones again. In return it takes 50 to 90 MB less memory there.

## Confirmation

- **System and commit:** Linux x86_64, Release, sample account. The films, pictures and numbers are from `loom` b4aab47838 and this change on it. The build I looked at last, also for `monochrome.png`, is `loom` 352e340e66 with this change: at a scale of 100 % it took 58 % of a core at rest, 79 % scrolling and 62 % after that, at 200 % 140 %, 172 % and 144 %. The branch is on 26d3667398, 15 commits later. There I ran the package tests and the lints, not the app. The page tests and the skins ran on 352e340e66, the Premium pages and the shared components are the same on both. The sample account has no Premium stickers, so both builds got 15 sample stickers with effects and a price list.
- **What you did in the app:** opened Telegram Premium > Premium Stickers by day and night, at a scale of 100 % and 200 %. The effect played once at opening and once for each sticker that was selected by scrolling, and went away. The stickers moved at rest and while scrolling. Did the same with Power Saving Mode on. Chose the Dictator theme, switched Monochrome on and opened the page again: stickers and effects were black and white, as in the build without the change.
- **What you didn't test:** Windows, the Mac, a machine with a graphics card, real Premium stickers from the server, a slow network.
- **Tests:** the page's own tests pass, 13 of 13, three of them new. Package tests on Linux: PremiumUI 8 of 8; LoomTelegram 380 pass and 3 fail, the same 3 on plain `loom` (`LibraryTests.testRuntimeHonoursTrustAndRoundTripsVersion2`, `PasskeysFlowTests.testClosingCancelsBothSourcesAndIgnoresLateResults`, `RobustnessTests.testMutatedVectorBinariesNeverCrashTheDecoder`). `lint-swift-size`, `lint-skin-coverage`, `lint-skin-branches`, `lint-screen-registrations`, `lint-postbox`, `lint-platform`, `lint-portable`, `lint-platform-gates`, `lint-native-ui` and `lint-libraries` pass. `lint-deps` finds nothing wrong, it only misses `tools/agent-harness`, which is not in my checkout. `tools/skins/test_contracts.py` passes.
- **Skins:** only `premium.features` uses PremiumStickerCarousel. `tools/skins/verify` with `--base` ran over the Premium pages for the built-in look, desktop-base and tdesktop in LoomDesktop: no difference in layout. One test fails, the badge width in `premium.limit` (81 instead of 86, the fonts of Linux), a page this change doesn't touch. LoomDesktop skips the comparison with the golden pictures of the Mac.
- **Not from this change:** on plain `loom` `skins/pack.py --check` and `tools/skins/verify` stop at "BrowserTab emits peerBadgeLoaded, which its contract doesn't list" (since #9396). To get past it I took that `emit` out of a temporary copy of the prelude. With the copy both skins pass the check. `lint-loom-check` reports five findings in `chatlist.list.loom` and `peer.info.header.loom`, the same without this change.

- [x] I confirm that I ran the full app with this change and saw that it works, or, for tests, tools and documents only, that I ran or checked what I changed.
