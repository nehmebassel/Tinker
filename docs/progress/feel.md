# Feel work (branch feel-work) — folds into PROGRESS.md

Bassel's "Build everything" (2026-12-18), the feel half: items 1, 2, 3, 4, 33, 36 (slots), the server
hooks 2–6 and replay sharing (43).

- [x] 1/4/36 Original sounds made in code (`core/synth.gd`): 42 slots (impacts, whooshes, splash, fizz, zap, cannon, gears, glass, crowd cheer/boo/gasp/ooh/clap/murmur, combo stingers, star chimes, hero and villain voice clips as wordless toon babble). Built on a worker thread at startup (~0.4 s on this VM in total). A file `assets/audio/<slot>.ogg|.wav` replaces any slot with no code change. Optional music: `music_boss.ogg`, `music_world_N.ogg`.
- [x] 36 `docs/SOUND_SLOTS.md`: the ElevenLabs list, waiting for Bassel's yes (credits + commercial-use plan)
