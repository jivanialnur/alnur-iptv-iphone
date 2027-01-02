# Alnur IPTV – iPhone app

Owner: Alnur. Writes romanized Gujarati / Gujarati – answer in the same, short and clear. Test properly before claiming it works.

## What he wants
- An iPhone version of his own IPTV player (Windows app = repo `alnur-iptv-windows`, Android tablet app = repo `alnur-iptv-android`).
- Device: **iPhone 18 Pro (small)** → **portrait-only browsing UI**, like the screenshot he shared from another IPTV app:
  large "Channels" title, search bar, "Most Watched" + "Suggestions" lists (logo + name rows), bottom tab bar
  **Live · Movies · Series · Library · Settings**. Player full screen (landscape allowed there).
- Same account / features as the other apps where possible: login (Xtream), categories, search, favourites, continue watching,
  resume, channel numbers, auto-next episode, swipe volume/brightness in player.

## Hard facts / decisions still open
- iOS apps can only be built on macOS (Xcode). Claude's sandbox is Linux → build on **GitHub Actions macOS runner** (this repo).
- DELIVERY: every new IPA → C:\Users\HP\Downloads AND C:\Users\HP\iCloudDrive\Downloads (shows on his iPhone; he installs via SideStore) + chat.
- **Decided 2026-11-23: free Apple ID + Sideloadly** (no $99 account). CI builds an UNSIGNED IPA; Sideloadly signs it on his
  Windows PC. Free-ID limits: re-install every 7 days, max 3 sideloaded apps, Developer Mode must be on in the iPhone.
- Player: AVPlayer can't play raw MPEG-TS live / AC3 interlaced well → use **MobileVLCKit** (VLCKit via CocoaPods/SPM).
  Streams need UA `VLC/3.0.21 LibVLC/3.0.21`; API needs MAG/Dalvik-like UA (see alnur-iptv-windows/CLAUDE.md "IPTV server facts").
- Server allows **1 connection at a time** (shared with PC and tablet).
- Suggested approach: SwiftUI app (native tabs/lists as in his screenshot) + VLCKit player screen; reuse the Xtream API logic
  from `alnur-iptv-windows/renderer/app.js` (probe UAs, list caching, favourites, resume points).

## Project layout / build (v1.0.0 started 2026-11-23)
- `project.yml` (XcodeGen) + `Podfile` (MobileVLCKit 3.6) – `.xcodeproj`/`Pods` are generated on CI, not in git.
- `.github/workflows/build.yml` (macos-15): xcodegen → pod install → xcodebuild unsigned → `AlnurIPTV-<ver>.ipa`,
  uploaded as artifact AND as a GitHub release (`releases/latest`). Bump `MARKETING_VERSION` in project.yml.
- No Mac / Swift here: compile errors are only seen in CI logs (`gh run view <id> --log-failed`).
- Code: `AlnurIPTV/` – `Xtream.swift` (API, UA probe, 503 retry), `AppState.swift` (account, lists cached in
  Application Support, favourites, most watched, resume / continue watching in UserDefaults), `Views/` (tabs Live ·
  Movies · Series · Library · Settings), `Player/` (VLCKit; stop + 0.8 s wait before next stream; 4 retries per UA then next UA;
  swipe left = brightness, right = volume; auto-next episode with 5 s countdown).
- **Simulator test** (job `simtest`): `test/mock.js` (mock Xtream: MAG/Dalvik-only API, VLC-only streams, 1 connection + 1 s busy)
  + `test/simtest.sh` launch the app with hooks (`AlnurIPTV/UITest.swift`: `-uitest_login`, `-uitest_play live:1001`,
  `-uitest_tab`, `-uitest_open`, `-uitest_next_after`, `-uitest_seekto`) and take screenshots. Results + PNGs go to the
  prerelease `simtest`; download with `gh api .../releases/tags/simtest` + asset ids (artifact host is blocked here).
- Player is presented with UIKit (`PlayerHost`), NOT SwiftUI fullScreenCover – the cover only allowed portrait.
  Open/close it ONLY via `AppState.play()` / `closePlayer()`: the tab views are paused under the full-screen player,
  so a SwiftUI `.onChange`/`.task` there does not run (1.0.1 bug: X stopped the stream but the black player stayed).
- All blocking VLC calls (stop/play/pause/seek) go through `PlayerController.vlcQueue`, never the main thread.
- App to background → stream stopped (frees the 1 connection); back to foreground → reopened (VOD at same time), landscape again.
- Swipe volume = iPhone system volume via hidden MPVolumeView (VLC volume reacted 1–2 s late).
- ATS: only `NSAllowsArbitraryLoads` – adding `...ForMedia` silently disables it (1.0.0 login bug). Test uses host
  `iptv-mock.test` (/etc/hosts) because localhost/IPs are exempt from ATS and hid that bug.
- Test log = app's own `Documents/iptv.log` (+ `HangWatch` main-thread watchdog), copied by simtest.sh.
- Versions: 1.0.0 first · 1.0.1 ATS/login fix · 1.0.2 X closes player, no freeze, background handling, instant volume
  · 1.0.3 (his wish) Live/Movies/Series open straight on the category list (no Most Watched / Suggestions /
  Recently Added; empty categories hidden, counts shown); search shows matching categories AND items
  · 1.0.4 no swipe hint text, volume % also for side buttons (KVO outputVolume), X in landscape → upright (chevron),
  controls inside safe area (Dynamic Island), full-screen button in portrait. Delivered to his Downloads.
- **PiP (his wish, home swipe → small window)**: MobileVLCKit 3 has no PiP. Branch `vlc4` = VLCKit 4 alpha
  (`pod 'VLCKit', '4.0.0a26'`) + ObjC `AlnurIPTV/PiP/PiPVideoView` (VLCDrawable + VLCPictureInPictureDrawable) +
  PlayerController as VLCPictureInPictureMediaControlling; starts PiP on willResignActive. With a18 everything played
  but `pictureInPictureReady` was never called (no "PiP ready" log) and `:start-time` was ignored (now: seek after start).
  Reference that works: github.com/cornejobarraza/expo-libvlc-player (VLCKit 4.0.0a26, Swift drawable).
  a26 builds and plays (1.1.0, pre-release, delivered to his Downloads as AlnurIPTV-1.1.0-PiP.ipa for a real-iPhone test).
  **Simulator reports `isPictureInPictureSupported() == false` → PiP can only be tested on his iPhone.** a26 has no
  `.buffering` state. Resume = seek after first frame (`:start-time` ignored by VLC 4).
- Repo was recreated PUBLIC on 2026-11-23 (history rewritten, server address removed; never commit it). Public = free CI,
  but macos-15 (arm64) jobs were "not acquired" for hours → workflow uses `macos-15-intel` (slower; simtest there shows
  MAIN HANG at app start / list load, not in the player – Intel simulator slowness, arm64 run had none).
  `main` = app-v1 (1.0.4). Use `[skip ci]` for doc-only commits.
- 1.2.0 (vlc4 branch, delivered 2026-11-23 to his Downloads, NOT yet tested by him): Windows-like player controls in
  Liquid Glass (`Player/Glass.swift`, `.glassEffect` under `#if compiler(>=6.2)`, build job selects Xcode 26.x):
  back/title+category, Rec (VLC startRecording → Documents/Recordings, Files app), Link copy, TV Guide (get_short_epg),
  Open in VLC (vlc-x-callback), mute, screen Fit/Fill/16:9/4:3, ±30, subtitle/audio menus, speed, sleep timer, PiP,
  GO LIVE (−behind) + elapsed. CI: `simtest` = iOS 18 sim via Xcode 16.4 (functional, all pass except PiP – sim
  unsupported – and Intel MAIN HANG at app start); `glass` job = iOS 26 sim screenshots (release `glass-<branch>`).
  · 1.2.x title never shortened (2 lines), landscape top buttons ViewThatFits labels → icons, long press on any glass
  button shows its name (env `glassHelp` → pc.say). · 1.3.0 Downloads (`Downloads.swift`: background URLSession, falls back
  to a normal session when the background service fails – it always does in the simulator; Documents/Downloads,
  Library → Downloads, offline play via `Downloads.shared.localURL`). · 1.3.1 middle swipe like YouTube (left third =
  brightness, right third = volume, middle: up = landscape / Fill zoom, down = unzoom / portrait / close).
  · 1.3.2 double tap left/right = −10/+10 s (adds up), hold right = 2x. · 1.3.3 short title keeps labelled buttons.
  1.3.3 sent in chat 2026-11-23 (PC was off). simtest: all pass except PiP (sim), Intel MAIN HANG at launch, and
  timing flukes (search) from the slow Intel simulator.
  · 1.3.4 grey buffered part on the VOD bar (`ScrubBar`, VLCMedia.Stats readBytes − demuxReadBytes over the measured
  byte rate; 64 MB prefetch). · 1.4.0 several users (Settings → Users; favourites / history stored per user key
  `username@host|…`, old data migrated to the first user). · 1.4.1 ALL UI text in English (his wish – keep it that way),
  confirmation dialogs attached to their buttons (iOS 26 shows them as popovers). · 1.5.0 Sound: boost 100–200 % via VLC
  `compressor` (limiter + make-up gain) and auto-level via `normvol`; set as media options, so a change reopens the
  stream (`pc.applySound()` → retry); right panel (landscape) / bottom sheet (portrait) + Settings; AppSettings decodes
  missing keys. · 1.5.1 ⬇ visible in the portrait player and on each episode row.
  1.5.1 delivered 2026-11-24 (Downloads + chat).
  · 1.6.0 (his 8-point list): Login/Add user has "Xtream Codes | M3U link" (`M3U.swift`: get.php link → Xtream login,
  other playlists parsed – live by group-title, file links → Movies; `Item.url` direct link, `Account.m3u`).
  Volume boost = VLC equalizer pre-amp (`player.equalizer`, flat, 200 % = +10 dB, applied live, no reopen) + compressor
  as limiter (media options; whether a media `:audio-filter` really applies is unverified). Auto-level REMOVED (his wish).
  Fill = `player.scaleFactor` = cover zoom from videoSize/view px (redone after rotation / when size known).
  Rotation bug (video small, left) → `PiPVideoView.layoutSubviews` keeps VLC subviews/sublayers = bounds.
  Grey buffer: baseline (read − demux) taken at start/after every seek. Time label tap = total ⇄ −remaining (UserDefaults).
  Downloads rewritten: foreground = URLSessionDataTask + Range into Application Support/parts/<id>.part (pause/resume
  from bytes on the phone, no ETag needed); app to background → rest via background session (Range), back → normal
  again; MB/s; "Save to Photos" (mp4 direct, else VLC sout `#std{access=file,mux=mp4}` remux, then PHPhotoLibrary addOnly).
  Mock: movie 5001 is throttled ≈1 MB/s (pause test), `/playlist.m3u` + `/get.php`. Hooks: `-uitest_dl_pause`,
  `-uitest_photos`, `-uitest_aspect fill`, `-uitest_add_m3u "Name|link"`.
  · 1.6.1: Fill/Fit = `videoGravity` on VLC's AVSampleBufferDisplayLayer (PiPVideoView.applyFill, re-applied every tick;
  VLC 4 scaleFactor/crop are ignored by that output – 1.6.0 Fill did nothing on his phone). Background downloads:
  `KeepAwake` (silent looping AVAudioPlayer, .mixWithOthers) keeps the app alive so the fast foreground download continues;
  off when no download runs / app returns; if another app interrupts the sound → hand over to background session.
  Photos: remuxed file is 640x360 identity transform (landscape) → "Photos doesn't rotate" = his portrait lock.
  · 1.6.2: 1.6.1 crashed right after "Save to Photos" on his iPhone – PHAsset.fetchAssets (read access, no
  NSPhotoLibraryUsageDescription → iOS kills the app; the simulator did not). Never read/fetch from Photos, add-only.
  · 1.7.0 (his wish: glass look): `Views/Theme.swift` – AppBackground (blurred accent blobs), GlassRow (ultraThinMaterial row
  background via `.glassRows()` on every Section), `.glassList()`, GlassSearchField (glass capsule pinned with
  safeAreaInset, replaces `.searchable`), Settings → Appearance (Auto/Light/Dark + 8 accent colours, applied to all
  windows via overrideUserInterfaceStyle/tintColor; AppSettings.theme/accent). Hook `-uitest_theme dark,purple`;
  glass job screenshots g5–g8 show the browsing screens.
  · 1.7.1 (his iPhone test: PiP works ✔; boost had no effect; background download not faster): boost = `player.audio.volume`
  100–200 (VLC soft gain, float_mixer is in VLCKit; the `equalizer` filter is NOT in VLCKit iOS → 1.6/1.7.0 boost did nothing);
  volume swipe continues above iPhone max into boost (hint "🔊 150% boost"), side button down resets boost.
  KeepAwake now starts on willResignActive (iOS refuses to START audio from the background – why 1.6.1 failed on device;
  the simulator does not suspend apps so simtest could not show it); stop() no longer deactivates the session.
  · 1.7.2 (audit): list cache per user (`<stableHash(key)>-<kind>.json`, old files migrated; switching users no longer
  deletes / re-downloads lists; logout/remove user deletes that user's lists + profile); fetch keeps lists only for the
  same user key; playing a stream pauses running downloads (1 connection) and resumes them on closePlayer
  (`pausedForPlayer`, hook `-uitest_play_during live:1000`); mute keeps the boost (unmute → applyBoost); no force-unwrapped
  API URLs (`Xtream.api` throws, also "not available for M3U playlists"); Library empty-overlay observes Downloads. Download
  getting 401 (connection still taken) retries up to 6× every 2 s. Mock movie 5002 = 0.4 MB/s (bg / player tests).
  · 1.7.3 (his pick 8 + 9): Library → Edit (EditButton) drag to sort favourites (`AppState.moveFav`, per kind, saved per
  user); channel rows: logo 84×56 on a light tile (dark logos visible in dark mode), semibold name, "CH n" capsule.
  Hooks `-uitest_favs 1000,1003,1006` (moves last to top); glass screenshots g9 (channels dark) / g10 (library favs).
  · 1.8.0 (his pick 2–5): Library → Recordings (`Recordings` store, renamed "Channel yyyy-MM-dd HH-mm.ts", play / share /
  delete; recordings not added to history); online subtitles (`OnlineSubs.swift`: SubDL + OpenSubtitles like Windows main.js,
  own ZIP reader with Compression raw deflate, `addPlaybackSlave`; player Subtitles → "Search online…"); TMDB (`TMDB.swift`:
  backdrop, story, cast photos, YouTube trailer, "More like this" = TMDB recs/similar that exist on the server, else same
  category); keys in Settings → Online services (`subdlKey/osKey/tmdbKey/subLang`); parental PIN (`Views/Parental.swift`,
  AppState lockedCats per user + adult regex auto-lock like Windows, long-press category → Lock with PIN; locked cats hidden
  from All/search). Mock: adult category 4, `/subdl/...`, `/subdl-dl/...` (test/media/sub.zip), `/tmdb/3/...` (key `testkey`).
  Hooks `-uitest_keys subdl=..,tmdb=..`, `-uitest_subdl_base/-uitest_subdl_dl/-uitest_tmdb_base`, `-uitest_subsearch YES`,
  `-uitest_pin 1234` (+ `-uitest_pin_keep YES`).
  · 1.8.1 (his wish): edge swipe = Back in the player (sideways from the left/right 40 pt edge, ≥70 pt, flat; landscape →
  portrait, portrait → close; hint "‹ Back"); volume swipe like VLC: a swipe starting below 100 % stops at 100 %
  ("swipe again for boost"), a new swipe starting at 100 % goes 100→200 % (and back down). Pure rules in `PlayerGestures`
  (selfTest via `-uitest_gestures YES`).
  · 1.9.0 (his "try karo" on my Mobbin-less suggestions; Mobbin MCP needs a paid plan): new **Home** tab first
  (`Views/HomeView.swift`: big Continue-watching card → plays on, rows Continue watching / Favourite channels / Last
  watched channels / Recently added movies + series); tabs now Home · Live · Movies · Series · Library – **Settings moved
  to a ⚙ button** (sheet) on Home and Library (6 tabs would hide behind "More"; `-uitest_tab settings` opens that sheet);
  Movies/Series categories = 3-column poster grid (`PosterCell`), Live stays a list; movie/series page = `HeroHeader`
  (TMDB backdrop or poster, title on dark fade); Live shows "Last watched" on top. Mini player NOT done yet (needs the
  player controller lifted out of PlayerScreen). Hooks `-uitest_open_cat movie:10`; glass screenshots g13–g16. iOS 18 simtest needs a long first launch on fresh runner images
  (now waits for "list live:"). Next: his feedback on 1.7.1 boost + background download on the real iPhone.
- 2026-12-14/15: GitHub macOS runners were 'not acquired' for ~13 h (all labels); back on 2026-12-15 04:00Z. 1.9.0 b56 (poster 2:3 fix + newest cache) built, simtest 50 PASS (only known PiP/Intel-freeze fails), sent in chat (PC off). `glass` job now runs ONLY on manual workflow_dispatch (saves macOS minutes).
- 1.9.1 (his wish): Home – "Clear" on Continue watching (header above the big card) and Last watched channels (confirm dialog; `clearCont`, `clearRecent(.live)`), long-press Remove on every card/tile (`removeCont`, `removeRecent`). Hook `-uitest_home_clear cont,live`; screenshot 26_home_clear verified, but its log check fails (app log lines of runs 24/26 are not flushed before the copy – log timing, not the feature). Delivered to Downloads + chat (b57).
- 1.9.2 (his wish, preview first): Home tab REMOVED again (HomeView.swift deleted); tabs Live · Movies · Series · Library · Settings. Main page per kind: All (→ segmented Categories | Channels/Movies/Series, `CatRoute.allCats`), history row under All (`HistoryView`: Live = Recently watched, Movies/Series = Continue watching; Clear + swipe/long-press Remove; `AppState.history/clearHistory/removeHistory`), then "My categories" (`AppState.myCats` per user+kind, Edit → `MyCatsSheet`: tap to add/remove, drag order; none chosen = all cats like before; long-press category = Add/Remove from My categories). Hooks `-uitest_mycats live:3,1`, `-uitest_open_all`, `-uitest_all_seg items`, `-uitest_open_hist`, `-uitest_hist_clear`. simtest 55 PASS (b58), delivered Downloads + chat. He wants a preview (mockup PNG) BEFORE building new UI.
- 1.10.0 (his pick after preview): Dynamic Island / Lock Screen Live Activities via widget extension target `AlnurIPTVWidgets` (project.yml app-extension, iOS 16.1, embedded → PlugIns/AlnurIPTVWidgets.appex; Sideloadly must sign it too – needs an extra App ID on the free account, UNVERIFIED on his phone). Shared `Shared/LiveActivityShared.swift` (IPTVActivityAttributes kind download/record/sleep, LiveActionIntent iOS17 buttons → `LiveActions.handler` in app). App side `LiveActivities.swift` (observes Downloads.$entries, recording/sleep hooks in PlayerController, `PlayerController.current`). "Now playing" island NOT wanted. Haptics (`Haptics`, Settings → Player → Vibration, UserDefaults `haptics`): volume 100 % / boost 200 %, brightness end, edge Back, rec start/stop, favourite, download done/failed, PIN ok/wrong, My categories add/remove/move, clear/remove, pull-to-refresh. NOT wanted: double-tap seek, 2x hold, channel change, Fill/Fit. simtest b61: island start/end + haptics PASS (16e_island.png shows ⬇ 53%); one flaky 'Movies continue watching' (history movie: 0 on slow Intel sim).
- 1.11.0 (his 7 picks, preview first): `Views/MovieTools.swift` – MovieMeta (quality / year / same-movie key from the title), GridFilter + GridFilterBar chips (Sort Default/Newest/Year/Rating/A–Z, last 3 years + Older, ★ 7+, Hide CAM; @AppStorage gridSort/gridRated/gridHideCam), merged versions = 1 poster ("N versions") + VersionsSection "Choose quality" on the movie page (`AppState.versions`), QualityBadge on posters, Watch later (`AppState.later` per user, Library section, detail + poster menu), preferred audio (`AppSettings.prefAudio` default Hindi, `pickPreferredAudio` on PLAYING), screen lock 🔒 (hold 🔓 1 s), AirPlay 📺 (mp4/m4v/mov → AVPlayerViewController with VLC UA header; mkv/ts → Screen Mirroring message). Mock: movies 5060–5065 (Scene 4K/FHD/HDCAM, Bidaai CAM, Anakh 2025, Old Film mp4) → 66 movies, cat 10 = 36. Built 2026-12-17 05:00 CAT after a Mac-runner outage the evening before (b62): simtest 67 PASS, all 1.11 checks OK. Sent in chat (PC off).
- 1.11.1 (his iPhone report: download starts 15–20 MB/s, falls to ~2 MB/s within seconds; pause+resume = fast again → server throttles each connection after a burst): `Downloads.checkSlowdown` – foreground data task, after 6 s, peak > 3 MB/s, > 40 MB left, speed < 50 % of peak for 4 s → cancel + relaunch from the .part size (cooldown 15 s); Settings → Player → "Fast download (re-connect when slow)" (UserDefaults `dlReconnect`, default on). Mock movie 5064 = 120 MB burst-then-slow; simtest 34_dl_reconnect PASS (b63). Sideloading uses an AltStore/SideStore-like app: choose "Keep App Extensions (Register App ID for Each Extension)" for the Dynamic Island widget. Delivered Downloads + chat.
- 1.12.0 (from an Instagram reel he sent: 5 UI rules; I advised 1–3 fully, 4 light, 5 no): only 4 text styles (largeTitle 34 / headline+body 17 / subheadline 15 / caption 12 – no .title/.callout/.footnote/.caption2/size: N for text; icons may keep own sizes), 8-point spacing in Views (4/8/16/24/32), poster grid columns spacing 8, GlassRow top light gradient, GlassSearchField highlight stroke + soft shadow. NO poster glow (scroll speed / battery). Built 2026-12-31 (b64, Mac runner queued ~2 h): simtest 69 PASS, glass screenshots checked – nothing cut off. Delivered Downloads + chat.
- 1.13.0 (his 2nd reel, 10 micro-interactions; he let me choose): `Views/Motion.swift` – SkeletonRows (shape of the category rows, pulsing, 0.2 s crossfade; log "skeleton <kind> shown"), poster → movie page zoom (`zoomSource`/`zoomDestination`, iOS 18 matchedTransitionSource + navigationTransition(.zoom); namespace via env `zoomNS` set in BrowseView), `rollingNumber` (.numericText) on download %, volume/brightness/boost hint, boost %, Downloads row; DownloadRingLabel (⬇ → ring → green circle with drawn ✓) used by DownloadButton + EpisodeDownloadIcon. Not done (my advice): tab pill glide / sheet recede (iOS does it), tilt, liquid heart, hold-to-confirm. b65 simtest 70 PASS. Delivered Downloads + chat.
- 1.13.1 (his 3rd reel = the "unslop" Claude skill, web-only; applied its checklist by hand): no emoji in UI messages – `IconMessage`/`MsgIcon` turns a leading emoji of toast / pc.say / player hint / download row into an SF Symbol (write new messages as "<emoji> text" with the emoji FIRST, map in Motion.swift); Settings → Appearance → Background Colourful / Soft (default) / Plain (`AppSettings.bg`, blob opacity ×1 / ×0.55 / 0). ALSO fixed a 1.11.1 bug found by simtest: download speed got stuck (EMA read back from the entry that is only published every 0.5 s) → re-connect often never fired; now `curSpeed[id]`. b67: 70 PASS incl. re-connect. Delivered Downloads + chat.
- 2026-11-27: his iPhone test – PiP works. vlc4 MERGED into `main` (1.7.1); work on `main` from now on (vlc4 = same).
- Not verifiable in the simulator: real audio volume swipe, real server streams.
