# Feel work (branch feel-work) — folds into PROGRESS.md

Bassel's "Build everything" (2026-12-18), the feel half: items 1, 2, 3, 4, 33, 36 (slots), the server
hooks 2–6 and replay sharing (43).

- [x] 1/4/36 Original sounds made in code (`core/synth.gd`): 42 slots (impacts, whooshes, splash, fizz, zap, cannon, gears, glass, crowd cheer/boo/gasp/ooh/clap/murmur, combo stingers, star chimes, hero and villain voice clips as wordless toon babble). Built on a worker thread at startup (~0.4 s on this VM in total). A file `assets/audio/<slot>.ogg|.wav` replaces any slot with no code change. Optional music: `music_boss.ogg`, `music_world_N.ogg`.
- [x] 36 `docs/SOUND_SLOTS.md`: the ElevenLabs list, waiting for Bassel's yes (credits + commercial-use plan)
- [x] 2 Wilder chain reaction (`ui/run_fx.gd`, observer only): sparks (metal) and dust (wood) at every hit, sized by impact; coloured bursts on part events (pop, light, catch, launch, switch); streaks behind fast parts; screen shake on big hits; a "CHAIN xN" counter with rising stingers and a crowd "ooh"; camera push-in and a flash on big chains and on the goal; "so close" near-miss detection (gasp). Slow motion is presentation only (push-in, flash, pitch), because a real time change would alter the physics step and break replay verification.
- [x] 1 SoundWatcher layers: whoosh when a part gets fast, clang/thud on hard hits, bounce on balls; new `sfx_events` convention so any new part can ask for a sound without touching the watcher.
- [x] 3 Pieces keep tumbling after a win or loss (Settings "After the end", default 3 s, 0 = off), then the result panel slides in. A tap skips. All state is set at once; only the panel waits. The outcome and hash are computed before (tests: 360 passed, hashes unchanged).
- [x] 4 `presentation_event(ev)` on the level screen (start, near_miss, chain, win, lose, idle) and `_cast_react(ev)`, a no-op unless a node named "Cast" exists. Crowd audio: murmur during the run, cheer + clap on a win, boo on a loss (softer after a near miss), result stingers.
- [x] 33 Polish: board buttons squash under the finger; result panel bounces in with a sound; haptic thump on big hits; Settings: Screen shake, Calm motion (reduced motion), After the end slider.
- [x] Hook 6: Settings server field says "Leave empty to use Tinker's server" and shows the address in use.
- [x] Hook 2: every campaign solve goes to the server with its solve time (coins on or off); stars and coins in a toast with a star chime; local star guess (same rule as the server) on the result panel.
- [x] Hook 3: free test runs (console switch, off by default) in `_start_run` and the out-of-tries check.
- [x] Hook 4: "Watch an ad for a hint" offer (`App.ad_for_hint`), and the paid hint row reads "Hint · free" when an ad already earned one.
- [x] Hook 5: ads.gd per-placement caps from the console (on/off, min level, cooldown, per session, per day in user://ads.json) for rewarded and interstitial; "networks" provider treated like admob (house until an SDK plugin ships); impressions send their format. Not done: the ad SDK plugin and passing the audience (rating, NPA, under-age tag) to real ad requests, which needs that plugin.
