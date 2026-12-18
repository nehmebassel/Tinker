# Tinker sound slots — the ElevenLabs list (generated 2026-12-18)

Every slot below already plays in the game: `game/scripts/core/synth.gd` makes an original placeholder
for it in code at startup. To replace a placeholder with a recorded or generated sound, drop a file
named `<slot>.ogg` (or `.wav`) into `game/assets/audio/`; `Audio` plays the file instead, with no code
change. Slots ending in `_loop` must loop seamlessly.

**Generated 2026-12-18** with ElevenLabs on Bassel's go-ahead ("nothing should be waiting", Dec 18 19:01 UTC),
on his Creator plan, which allows commercial use. Every slot below now ships as `game/assets/audio/<slot>.ogg`
(the synth placeholder stays as the fallback). Models: effects `eleven_text_to_sound_v3`, music
`eleven_music_v2_5` (instrumental), voices `eleven_v4` (hero: VALF, villain: Alan Ace, both ElevenLabs library
voices). Processing (`tools/audio/proc.py`): silence trimmed, one-shots peaked at -3 dBFS, loops and music
levelled and made seamless with an equal-power crossfade of the tail into the head (0.25 s for effects, 2 s for
music). Voice lines are cut to start at the first spoken word. The full record (slot, prompt, generation id) is
`docs/SOUND_MANIFEST.tsv`. The world_N and boss music slots were not made: no level plays them yet.

Style for all of it: bright, playful anime-cartoon game, clean and punchy, no copied themes or voices.
Voices are short wordless or one-word reaction clips for the game's own original hero and villain;
there is **no player voice chat** anywhere in the game.

## Machine and physics (one-shots unless marked loop)

| Slot | What it should sound like | Length |
|---|---|---|
| whoosh | quick air swish of a small part flying past | 0.4 s |
| whoosh_big | heavy swing of a big part or pendulum | 0.8 s |
| clang | big metal part hits metal, ringing | 0.9 s |
| clang_small | light metal tap | 0.4 s |
| thud | heavy wooden block lands on wood | 0.35 s |
| bounce | rubber ball bounce, springy | 0.35 s |
| roll_loop | ball rolling on a wooden plank (loop) | 1.2 s |
| splash | object drops into water | 0.9 s |
| sizzle | flame touches something, short sizzle | 0.8 s |
| fizz | fizzy reaction in a bottle building up | 1.2 s |
| zap | electric spark when a circuit closes | 0.35 s |
| magnet_hum_loop | low electromagnet hum (loop) | 1.0 s |
| cannon | small toy cannon shot, punchy, not scary | 1.1 s |
| gear_click | one gear tooth click | 0.06 s |
| glass_ring | wine glass ringing at its pitch | 1.4 s |
| glass_shatter | glass shatters (resonance level) | 1.0 s |
| laser_hum_loop | soft light-beam hum (optics) (loop) | 1.0 s |
| pendulum_tick | pendulum passing the middle, soft tick | 0.08 s |
| pressure_hiss | gas pressure releasing (Boyle levels) | 0.7 s |
| cork_pop | cork pops out of a bottle | 0.3 s |
| chain_hit | quick metallic hit in a chain reaction | 0.3 s |

## Game feel

| Slot | What it should sound like | Length |
|---|---|---|
| combo_1 / combo_2 / combo_3 | rising 2-, 3-, 4-note stingers as a chain reaction grows | 0.2–0.3 s |
| star_1 / star_2 / star_3 | three bell chimes, each higher, the third bigger | 0.6–0.9 s |
| near_miss | "so close" two-note sting | 0.25 s |
| result_win | short triumphant fanfare | 0.5 s |
| result_lose | short falling "aww" phrase | 0.55 s |
| panel_in | soft swoosh when a panel slides in | 0.25 s |
| toast | tiny notification chime | 0.18 s |

## Crowd

| Slot | What it should sound like | Length |
|---|---|---|
| crowd_cheer | small arena crowd cheers and whistles | 2.4 s |
| crowd_boo | playful crowd boo (comic, not hostile) | 2.0 s |
| crowd_gasp | crowd gasps together | 0.9 s |
| crowd_ooh | crowd "ooooh" as something nearly happens | 1.4 s |
| crowd_clap | applause | 2.0 s |
| crowd_murmur_loop | quiet crowd murmur while the machine runs (loop) | 2.4 s |

## Characters (original designs; voice clips, not chat)

| Slot | What it should sound like | Length |
|---|---|---|
| hero_cheer | the young inventor hero: bright "Yatta!"-style happy shout (original voice, no catchphrase from any show) | 0.9 s |
| hero_hmm | hero thinking "hmm" | 0.6 s |
| villain_laugh | the comic villain's theatrical laugh | 1.4 s |
| villain_grumble | villain annoyed grumble when the player wins | 0.8 s |

## Music (loops, replace the four current tracks and add world themes)

| File | What it should sound like | Length |
|---|---|---|
| music_menu.ogg | upbeat anime-style title theme, light and hopeful | 60–90 s loop |
| music_map.ogg | adventurous world-map theme | 60–90 s loop |
| music_build.ogg | calm, curious building music | 60–90 s loop |
| music_run.ogg | energetic chase music while the machine runs | 30–60 s loop |
| music_boss.ogg | boss level against the villain, tense but fun | 60 s loop |
| music_world_N.ogg (one per world) | variation of the build theme in each world's mood | 60 s loop |

The music files beyond the current four are optional: the game uses `music_build.ogg` when a world
theme is missing.
