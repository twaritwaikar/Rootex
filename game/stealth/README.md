# The Raid (four chapters)

A young vampire trainee, a wizard under Balthazar's hypnosis without knowing it, goes from
raiding the wizards' island to breaking the Diamond: The Raid, The Study, Weak Island and The
Diamond. Each chapter ends at its goal with a dialogue which leads into the next one.

Run `Game.exe` from a build of this repo; `game/game.app.json` starts `game/stealth/scenes/opening.scene.json`, the
opening cinematic, which leads into the start menu (`menu.scene.json`).

## Controls

| Key | Action |
| --- | --- |
| WASD | Walk, relative to the camera, always crouched |
| Shift | Run (wardens within a few steps hear you) |
| Mouse, arrows | Turn and tilt the camera (walking never turns it) |
| E | Surprise attack: behind a warden and close, in any light |
| Esc | Pause: resume, volumes, look and mouse speed, graphics, restart, main menu (in a fight, while choosing a skill) |
| R | Restart |
| F9 | Feedback: freezes the game. Drag to crop, type, Ctrl+Enter saves, Esc cancels |
| F1 or ` | Debug panel, docked to the left edge and see-through (mouse or keys): collage filter sliders, resets, fights, speeds, camera, toggles. Changes are kept in debug_settings.lua (not in git); "Restore defaults" removes it |
| Enter / Space | Continue |
| Up / Down, W / S, wheel | Move through the replies (a list longer than the box scrolls); Enter, Space or a click answers |
| 1 - 6 | Pick a reply by its number |
| 1 - 4 | On the opening card: jump to that chapter |

### Mouse

Everything that can be chosen can be pointed at and clicked: the start menu and save slots, pause, the
Graphics page (arrows beside the chosen value), the opening card, replies, lines of a conversation (click
anywhere), skills in a fight, the debug panel and feedback. While exploring the mouse turns the camera, and
while notes play its left button parries.

| The cursor is | When |
| --- | --- |
| Hidden and held | Exploring, and in a fight whenever there is nothing to click |
| Shown, kept inside the game's window | The opening card, conversations, choosing a skill, lines and scenes of a fight that a click goes past |
| Shown and free | Start menu, pause, Graphics, debug panel, feedback |

Switching to another window always lets go of it. A resting cursor never takes the highlight from the keys or
the pad: it moves only as the mouse does. A click which brings the window back, or which is pressed on one
screen and let go on another (or in feedback or the debug panel), does nothing else, and no such click parries.
The screens are in `scripts/mouse.lua`: an element with `hit="name:number"` can be pointed at.

## Game pad

XInput pads (Xbox and compatible) work everywhere the keyboard does, and can be plugged in or out at any
time; pulling out the pad in use pauses. Prompts and the notes of a fight show the pad's buttons while it was the
last thing used, and keys again after a key. The buttons of each action are in `scripts/input.lua`.

| Button | Exploring | Menus, dialogue, fights |
| --- | --- | --- |
| Left stick | Walk, as fast as it is pushed; click to run until you let go | Choose (menus, skills, answers) |
| Right stick | Look | |
| D-pad | | Choose and change; keys of your blows |
| A | | Confirm, continue, skip; note on the S key |
| B | | Back, resume; note on the D key |
| X | Surprise attack | Note on the A key |
| Y | | Note on the W key |
| RB / LB | | Parry: the beat your blow lands, and each of an enemy's (left click, F or E on the keyboard) |
| RT | Run (hold) | |
| Start | Pause: resume, volumes, look speed, restart level, main menu | In a fight, while choosing a skill |

"Look speed" (the menu's Settings, or the pause menu) is how fast the arrows and the right stick turn the camera,
and "Mouse speed" how far the mouse turns it. The pad's
glyphs are drawn by `python game/stealth/ui/gen_pad_art.py`.

## Graphics settings

Menu → Settings → Graphics, or Pause → Graphics, by mouse, keys or pad: quality preset (Low, Medium, High), display (windowed, borderless, exclusive
fullscreen), resolution, VSync, frame cap, ambient occlusion, anti-aliasing (FXAA only: the engine has no
MSAA or TAA), bloom, shadows (sun and lamps; Low halves the maps), floor reflections, collage filter and
reset. A new display mode or resolution is applied with Enter and reverts after 12 seconds unless kept.

The settings are global, in `graphics.cfg` beside the saves (`%LOCALAPPDATA%\TheRaid`, `scripts/graphics.lua`), and
override what every scene's camera switches on or off; scenes keep how an effect looks. Borderless and a
maximised window draw at the screen's size (the engine has no render scale). Test runs keep it only in
`RTX_SAVE_DIR`; with `RTX_WINDOW` set the saved window is not applied.
The page is its own document (`ui/graphics.rml`), shared by the two menus.

## Feedback

F9 works in the menu, levels and fights (not in the editor). Each save is a folder
`feedback/<date_time>/` at the repo root (not in git) with `screenshot.png` (the frame, or the crop)
and `feedback.md` (the text, scene, game state and crop rectangle). The code is `game/feedback.cpp`;
`scripts/feedback_state.lua` says what game state is noted. Test scripts use `Feedback.open()`,
`Feedback.crop(x, y, w, h)` (frame pixels), `Feedback.text(s)`, `Feedback.save()` (returns the folder,
call it a frame or more after `open`), `Feedback.cancel()` and `Feedback.isOpen()`.

## Battles

A warden whose suspicion fills chases you and starts a fight when they reach you; a surprise
strike starts one with a free hit for you. Each chapter's goal is guarded by a boss. Winning puts
the enemy to sleep; losing restarts the level.

| Key | In a fight |
| --- | --- |
| W / S, Enter or Space, 1 - 6 | Choose a skill |
| W A S D | The wind-up of your blows: press each key as it reaches the star |
| Left click (or F, E) | Your blow's connect, on the beat it lands. Against the enemy's, parry each hit on its beat |

The rules are in `battle/rules.lua` and `data.lua`; `battle/view.lua` stages them.

A fight with a warden is never staged where you happen to meet them. Each chapter has two or three combat
hubs ("hubs" in `levels/chN_*.py`): open floors, marked by an inlay, with room for the fighters and every
camera shot. The nearest one is used (one in sight of where it started if possible), behind a quick shutter
(`scripts/shutter.lua`); afterwards you are back where you were and the warden sleeps where they stood.
`build_level.py` checks that nothing stands in a hub; `battle/arenas.lua` lists them for the fight.

The camera breathes with you (debug panel "Combat camera breathing").

Each boss is fought on a stage of its own: the Waking Ward in a circle of rune stones, Ysolde in her
study of experiments, Tamsin in the burnt training yard and Balthazar in the Diamond's vault. The set
folds up as the fight starts, flares when the boss enters its second phase and folds away at the end.
`tools/boss_stages.py` makes the sets (each stands far outside its level, as `BossStage`) and
`battle/stage.lua` moves them; the spot in `arenas.lua` named `boss` is only used where there is no stage.

The way into a boss fight (`battle/entrance.lua`, about five seconds): the level dissolves from around
the two in torn blocks and flakes, the floor under their feet last (`RTX.SetWorldFade`,
`basic_pixel_shader.hlsl`; a material with any rim light counts as part of a character and stays), they
drop as black fog (`ui/veil.rml`) climbs the picture, the stage assembles under them as it lifts away,
they land and look around, and the fight begins. Once a chapter's entrance has been seen, Enter or
Space skips it.

### Winning a fight

`battle/victory.lua`: she turns her back on the fallen and breaks: flares, the handstand spin ("1990"), or a
shuffle into a butterfly twist, one of them a fight in turn, turning round as it starts and folding her arms (or
dropping to a knee) on the last hit of the jingle (`victory.wav`; boss fights play `victory_2.wav` when it is
there). The scene moves on a few seconds later; Enter or Space skips it. The routines are cut from Mixamo clips by
`tools/gen_victory.py` (see `CHARACTERS.md`); without them she only stands.

### Rhythm combat

The fight runs on the music's time (without a track, on a steady beat of its own). Notes slide along one lane
across the middle of the screen into the beat star, every one on a drum hit of the music; within 50 ms is perfect,
110 ms good. A star rests at the end of your health bar and jumps to the
lane's end as there is something to press, turning a step on every beat wherever it is. Everything which bobs or pops has one swing, with no bounce (`ui/ease.lua`,
tested by `ui/test_ease.lua`): slowly back to the far end, then fast home, stopping dead. The bob hits on the beat, in the
star, the lane and the fighters' idles; the panels stay still. The lane swells and glows on it, and under it the whole pattern of the move stands in a row,
the next note larger. A note bursts as it is hit, a
perfect one far more brightly, with a strike of light through the star and a flash along the lane; a miss breaks
in red. The mouse note also lands on the enemy: a ring, sparks, a short hit stop (stage only, the notes run on the
music) and a jolt of the picture, with no camera movement. Every drum of the music is answered by the lane, the
fight's key light, the fighters and the sides of the screen, more as the hype climbs (`battle/pulse.lua`; anything
else may call its `hit(band)`). They are drawn a few frames ahead
of the sound, to make up for the frames waiting for the screen (`config.rhythm.lead`, ms, overrides it).

Enemies parry too. Each blow of a move may be turned aside, more often the higher the enemy's level is above the
player's (15% from one below, 50% level, up to 70%; two thirds of that for a faultless move), for a quarter of the
damage and no Break or stun. A move parried whole is countered at once: two blows more than the move had, close
together on the drums, to be parried like any other. Bosses are always above the expected level. The numbers are
`tuning.guard`, `tuning.enemyCounter` and each chapter's `enemyLevels` in `battle/data.lua`.

A boss fight plays its whole track. Any other fight loops one of the battle track's sections (30 to 36 s of it,
whole bars with drums from the first beat; picked at random, not the same twice running). `gen_beatmaps.py` chooses
them (`SECTIONED`, `BARS`) and writes them as `sections` in `battle/beatmaps.lua`; the engine loops a stretch of a
track with `MusicComponent:setSection`, so the game needs a build with it (else the whole track plays). The beat
editor's **Plays** picks a section or the whole track.

The chosen skill's banner and chain bob out along the line from her chest; the others are still. The action points are diamonds in an
arc beside her shoulder (white dots for those not held), riding gently up and down with how loud the track is,
each a moment after the one below. The loudness is measured ahead,
into `battle/loudness.lua`: after changing a combat track, also run `python game/stealth/tools/gen_loudness.py`.

- Every note sits on a drum hit of the track, and its key is that drum's: A the kick, S the snare, D a tom or
  another drum. A move's pattern says how many notes it has and where it rests; the drums say when they come,
  never closer than a third of a second. Where the drums rest (intros, breakdowns, a track's end) no note is
  put in: the fight waits for them. Only without drums at all (no local music, or a
  track the analysis finds none in) are the notes on the beat, with the keys the pattern writes.
- A move of yours is a wind-up of keys, a short figure said again after a rest, and then its
  connect: a parry on the drum hit the blow lands, shown as a mouse with its left button lit (the bumper on a pad).
  Blood Thorn connects twice. The blow is animated to meet that hit.
- It does its damage times the share of its notes hit, times what the hype meter's level is worth (below). With
  every note missed it fails: nothing lands, no AP is gained, and the AP spent stays spent. Veil's healing
  follows the same rule.
- An enemy's move is parries only, one on the drum hit each of its hits lands, 0.76 s apart at least
  (`battle/data.lua`). A parry within 90 ms early to 40 ms late parries it, and gains AP; a looser one, from
  180 ms early to 70 ms late, only gets clear. Missed or mistimed, the blow does its damage. A move parried whole
  is countered.
- Melee moves (Lantern Cleave, Feigned Cleave, Ward Slam, Yard Combo, Riposte) close in, and their notes spring
  out near the star with little time to react. The rest are cast from a distance.

**Hype meter** (bottom right). Perfect timings (a parry is one) fill it, a good holds it, a miss drops it to
the bottom and clears it, and it lasts for the fight. Each level takes one more perfect than the one before
(`Data.hype` in `battle/data.lua`):

| Level | Perfects in a row without a miss | Damage and healing |
| --- | --- | --- |
| BOOOOOOOO | 0 | x1 |
| BOOOOOORING | 1 | x1.2 |
| YAWNING | 3 | x1.4 |
| AWAKE | 6 | x1.6 |
| SHAKING | 10 | x1.8 |
| BLAZING | 15 | x2 |
| HELL YEA! | 21 | x2.2 |
| ETHEREAL | 28 | x2.95 |

The badge names the level and shows the way to the next; the multipliers are not shown on screen.

Each name acts itself out, letter by letter (`battle/hype_names.lua`; names and which act each has in
`battle/hype.lua`): BOOOOOOOO jeers and sags, BOOOOOORING is pressed down by a run of itself scrolling in from
above, YAWNING opens like a mouth, AWAKE snaps open, SHAKING quakes, BLAZING has a flare running along it,
HELL YEA! is shouted in, and ETHEREAL is laid in travelling purple mosaic (the fire shader's alpha 253).

A bar fills towards the next level and the level's name catches fire with it, flames licking out above past
half way. Each level bobs the badge and the chosen skill harder on the beat and sharpens the colours; ETHEREAL
turns the combat UI purple and white, all but the health bars and action points, and burns purple. No text,
number or note bobs. A collage of torn paper, iron thorns and chain lies round the screen under the rest of the
UI and closes in a step with every level (2.6% of the screen's height at the bottom level, 10.7% at HELL YEA).
At ETHEREAL it draws back out and the fight's soft vignette turns purple in its place. It eases, falls back on a miss
and leaves with the fight (`battle/hype_view.lua`, art by `ui/gen_art.py`; `TOP_FRAME` in `ui/build.py` brings
the frame back at ETHEREAL, in purple). Rule in `battle/hype.lua` and `battle/rules.lua`, staging in `battle/hype_view.lua`; the
levels' colours are made by `ui/build.py` (after a palette change also run `ui/gen_rhythm.py`); the fire is
`rootex/core/renderer/shaders/ui_fire_pixel_shader.hlsl` (text with alpha 254, and images of
`ui/img/rtx_fire.png`).

| Skill | Keys of the wind-up, then connects |
| --- | --- |
| Strike, Shadow Strike | 2 and 2, then 1 |
| Veil | 3 and 3, then 1 |
| Blood Thorn | 3 and 3, then 2 |
| Umbral Fang, Snuff | 3 and 3, then 1 |
| Eclipse | 3, three times, then 1 |

The patterns are written in `battle/patterns.lua` (data only; the format is at its top). Their keys are only
played where there are no drums; on the drums, D comes with a tom or another drum and W not at all. How many
keys a fight asks for is there too (a key past the limit is folded into A or S):

| Fights | Chapters 1 and 2 | Chapters 3 and 4 |
| --- | --- | --- |
| Regular | A S | A S D |
| Boss | A S D | A S D W |

A hit key sounds in the key of the track: A and S a thick burst with a boom under it, D and W a short, soft, wet
cut in three slight variants played in turn. Each has a crack and a knock over it so that it lands at once. A
press on the mouse note has its own sound (an iron parry, or the blow connecting), a low boom comes in under
every hit as the hype climbs, and the music dips for a moment under each. `python game/stealth/tools/gen_rhythm_sfx.py` makes five takes of W
and a page to try them (`game/assets/sfx_candidates/rhythm_keys.html`); `--install "battle=2 ..."` with the picks
writes all the key sounds to `audio/`, and `build_level.py` gives the levels their voices.

"Beat latency" in the debug panel is taken off every press, for a
slow screen or keyboard (the sound device's own delay is already counted). Drum hit and beat times come from
`battle/beatmaps.lua`: after changing a combat track, run `python game/stealth/tools/gen_beatmaps.py`
(add `--clicks <dir>` for copies with a click on every hit, a sound per drum, to check by ear, and
`--plot <dir>` for pictures of the kick, snare and tom with a spectrogram). Held notes are separated from
strikes first (harmonic/percussive separation), so bass lines, chords and leads are not played on; of the drum
strikes left, the clearest are kept, no closer than a third of a second. The script's head says how, and it
prints each track's stretches without drums. The grid of beats, which only moves what is seen and spaces the
patterns, is followed from the sharp attacks of the mix; a downbeat heard elsewhere than found is moved with
`DOWNBEAT_SHIFT` in that script.

### Instrument duel (a first slice, off by default)

A second fight design, played on the same stage with the same HUD. Turn it on with F1 → Toggles →
"Instrument duel"; a regular fight is then the duel against a Warden (340 HP), and Balthazar's fight
(Chapter 4) is a duel too. It needs the track's stems in `game/assets/music/stems/<boss|boss_final>/`
(drums, bass, guitar, piano, other, vocals: 16 bit WAV). They are made from licensed music and are
local only; without them fights stay as they are.

A turn is five two-bar slices of the track: CHOOSE a skill, LISTEN to the enemy's phrase, ECHO it (the
defence), then ATTACK twice on the chosen skill's instrument. The echo and the attack each end on a click,
which finishes the spell.

| | Keyboard and mouse | Pad |
| --- | --- | --- |
| On the beat / off the beat (hold the long ones) | Space / W | RB or A / LB or d-pad up |
| The closing click | Left button | RT |
| Strike, Blood Thorn, Umbral Fang, Snuff, Veil | 1 - 5 | X, Y, B, LB, RB |
| Move and confirm | W / S, Enter | d-pad or stick, A |

Notes in a row raise the hype meter, a level for every four, which is also what multiplies the damage
(x1.25 from HUH, x1.5 from WOW, x1.75 at ETHEREAL from 28). A miss drops to the bottom. Numbers and moves:
`battle/duel_data.lua`; rules: `battle/duel_rules.lua`; note times: `battle/duel_charts.lua`, written by
`tools/gen_duel_charts.py`. Tests: `texlua game/stealth/battle/test_duel.lua`.

### Rally combat (the Warden's fight, off by default)

F1 → "Rally combat" (ahead of the ether combat and the duel). The boss song plays through; the enemy throws
blows along up to four lines for two bars, then leaves two bars quiet. Only a perfect parry (arrows, or the pad's
face buttons; within 70 ms) counts: it sends the blow back, and one the enemy throws back again is a rally, each
exchange worth more. One press takes every blow landing on that line at the same moment. Hold A W D S or Space
(pad: LB RB LT RT, d-pad down) to have your parries fill Fire, Lightning, Ward, Mend or Drain, which fire by
themselves. The hype meter multiplies the damage you deal and take; ETHEREAL needs a flawless run. `[` and `]`
shift the timing. F1 also has the enemy's level, what it plays, the kick lift and the sizes of the hit effects and
the orbs' aura; a small example beside the panel shows the setting under the cursor. Numbers:
`battle/rally_data.lua`; rules: `battle/rally_rules.lua`; view and stage: `battle/rally_view.lua`,
`battle/rally_stage.lua`. Tests: `texlua game/stealth/battle/test_rally.lua`, and in the game
`tools/testing/rally_test.lua`.

### Ether combat (the Warden's fight, off by default)

Turn it on with F1 → Toggles → "Ether combat"; a fight with a warden is then this one, against a Warden of
700 HP with you at 100. It wins over "Instrument duel" if both are on. It needs the boss track's stems in
`game/assets/music/stems/boss/` (as the duel does); without them fights stay as they are.

The hype meter is in it, with the other fights' steps and damage multipliers: a press within 50 ms builds it, and
every note lands harder the higher it stands. Its top, ETHEREAL, is a stage of its own, only for flawless play
(28 perfect notes with nothing missed): half as much damage again as the level below, but a parry let through
costs 8 HP (4 at the bottom, 6 just below). A miss at ETHEREAL drops one level. Lower down it drains the level's
bar, and a level is lost only by missing on an empty one (five in a row from a full bar). `Data.meter` in
`ether_data.lua`.

The song plays once, from near its start, with the instrument you follow far in front. Two lanes of notes
come in: hit them on your turn to fill the ether of a skill, which fires when full. The Warden then answers
for two bars: parry their notes, 4 HP for each let through (up to 6 with a high meter). A skill not filled in 14 bars and they strike
first. Staying on the ether builds Fervor (+5 a bar, +4 a missed note of yours, -4 an enemy bar); full, it
lashes out for 20 HP at the end of an enemy turn. A song which runs out is a lost fight.

| | Keyboard | Pad |
| --- | --- | --- |
| Top / bottom lane (hold the long ones) | W / Space | RB / A |
| Strike (8 notes, 60), Rage (16, 120), Flood (32, 280) | 1, 2, 3 | d-pad left, up, right |

Rage is angry: its notes come faster, with more of them, jagged. The enemy's always are. F1 also chooses
which instrument each skill follows (Drums, Guitar and Choir by default; the enemy plays the drums, and a
bar a track leaves empty borrows them) and the difficulty, which is the grid the notes land on: 1/4, 1/8,
1/16 or 1/32 notes of the song's own beat. Numbers: `battle/ether_data.lua`; rules:
`battle/ether_rules.lua`; beat maps: `battle/ether_maps.lua`, written by `tools/gen_ether_maps.py` from the
beat mapper's saves. Tests: `texlua game/stealth/battle/test_ether.lua`, and in the game
`tools/testing/ether_test.lua`.

### Beat Editor

The editor edits `battle/patterns.lua` over the music: `tools\testing\build.ps1 -Target Editor`, run
`build\editor\Release\Editor.exe` from the repository root, then View > Windows > Beat Editor.

1. Pick the **Pattern** (your moves, and each enemy's attacks) and the **Music**. Without the local tracks,
   there is the committed victory loop, or a plain click on each beat.
2. The timeline has the waveform, the rise of loudness, the drum hits the game reads and the beat grid (strong
   lines are bars). Click a lane to add a note, drag to move it in time or to another key, right click to
   delete, or select it and press W A S D. **Connect** (or **Parry**) is the left click. Ctrl+Z and Ctrl+Y
   undo and redo. Wheel scrolls, Ctrl+wheel zooms.
3. **Play** (Space) plays from the playhead (click above the notes to move it), looping the pattern with a tick
   on each note; a pitch for each key. **First beat the pattern may start on** moves it along the track.
   **Play as a fight would** puts them where the game does from that beat: on the drums, with the drums' keys
   (rings in the lanes), which is what is then ticked and played along to.
4. **Play it** loops the pattern while you press W A S D and click the timeline on the connects, and lists how
   early or late each note was. "Take that as my latency" corrects for your sound device and keyboard (it
   stays in the editor; the game's is "Beat latency" in F1).
5. **Save** (Ctrl+S) rewrites only the patterns you changed. It refuses what the fight could not play (the
   wrong number of blows, blows under two beats apart, notes under half a beat apart); gaps the rules tests
   dislike and keys a chapter folds into others are noted. No restart: a running game reads the file at the
   start of each fight. **Save and fight in game** starts the game (build it first) in a fight with that
   enemy and attack, or with your move to pick.

**Heard as** plays the pattern with a chapter's limit of keys. **This music has its own version** writes a
pattern under `tracks` for that track alone.

## Being noticed

A warden notices you when you are inside their view cone and nothing is in the way, the sooner the
closer you are; light and shadow make no difference. Running within a few steps is heard, walking is
not. The cones are not drawn: a warden stops and turns to look, then gives chase. Come from behind to
get the surprise attack. The crouch is the real crouch clips (`scripts/locomotion.lua`).

## Files

- `levels/chN_*.py`: one chapter each: layout, lamps, patrols, colours and all of its text.
- `scripts/config.lua`: gameplay tuning, shared by all chapters.
- `tools/build_level.py`: checks every chapter (patrols clear, goal reachable) and generates
  `scenes/`, `scripts/levels/`, `materials/` and `textures/`. Run it after editing a level and
  don't hand-edit those. Key bindings live in the scenes it generates.
- `scripts/follow.lua`: the exploring camera trails the player on a spring and catches up; `camera.drift` in
  `config.lua` is the most they move from their place on screen
- `scripts/camera_rig.lua`: places that camera and its shoulder offset against the level's wall boxes, so that
  no wall ever cuts the view and the player keeps their place on screen
- `scripts/raid.lua` (flow, player, camera), `wardens.lua`, `world.lua` (collision, sight, light),
  `ui/hud.rml`.
- `scenes/*.probes.json`: baked environment light. `build_level.py` places the probes (a grid, or a
  level's own `"probes"` list); bake again after changing a level's layout, lamps or surfaces, by running
  each chapter's scene with `RTX_BAKE_PROBES=1` or with "Bake Light Probes" in the editor, then commit
  the files. The debug panel's "Environment lighting" switches them off to compare.

A chapter may have up to 16 lamps and 8 wardens (the renderer's light limits).

## Sequences

The fight choreography, opening cards, dialogue and ending are in `sequences/*.seq.json` (one per
moment; chapter 1's dialogue lines are in "Story (Ink)" below), played by the engine sequencer (`docs/engine/sequencer.rst`). Their clip types are in
`battle/clips_fight.lua` and `battle/clips_story.lua`. Where a file is missing, the Lua in
`battle/view.lua` and the level's own text stand in; where it exists, it wins.

To watch one, set `RTX_SEQUENCE` to its file and start the chapter's scene. Fight sequences loop on
stage and are read again when saved; for the others, save and press R.

    $env:RTX_SEQUENCE = "game/stealth/sequences/skill_eclipse.seq.json"
    build\game\Release\Game.exe game/stealth/scenes/raid.scene.json

## Story (Ink)

The first chapter's closing conversation is written in [Ink](https://github.com/inkle/ink) in
`story/raid.ink`. Edit it in any text editor or in [Inky](https://github.com/inkle/inky), save, and start
the game (or press R): nothing has to be generated. The other chapters' lines are still in their
`levels/` files and sequences; a `story/<chapter>.ink` takes over once that chapter's `say` clips are
turned into `beat` clips as in `sequences/dialogue_raid.seq.json`.

    Ysolde: Why did you come? # beat: question

    * ["To take what my coven needs."]
        Ysolde: Needs! # beat: proud
    * ["I was told to."]
        Ysolde: By whom? # beat: doubt

    - Ysolde: Up to my tower with you. # beat: taken
    -> END

- **Lines**: `Name: words`. A line without a name is the same person going on. `You` is the player.
- **Choices**: start with `*`. Keep the text in `[square brackets]`, or the chosen reply is said again as
  a line. The screen has room for two. `-` brings the branches back together.
- **Conditions**: set `VAR brave = false` at the top, change it with `~ brave = true`, and put it in front
  of a choice (`* {brave} ["Let me go."]`) or in a line (`{brave: You: No.|You: Please.}`). Join two
  with `&&`. A label also works: `* (asked) [...]`, then `{asked}` later.
- **Staging**: `# beat: name` plays the clips at that marker of `sequences/dialogue_<chapter>.seq.json`.
  A line without it leaves the staging as it is.
- **Mistakes**: if the file can't be used, the console says `[ink] ERROR` and why, and the chapter plays
  the dialogue written in its `levels/` file, so the game goes on.

Inky accepts some things [Narrator](https://github.com/astrochili/narrator), which runs the file, does
not. The game refuses a file with threads (`<-`), `INCLUDE`, `EXTERNAL`, `TURNS()`, `TURNS_SINCE()`,
diverts kept in variables, `~ name()` calls on their own, `mod`, text with `{...}` stored in a variable or
two `{...}` conditions on one choice. Also avoid these, which are not checked: joining text with `+`,
choices whose text has `{...}`, a `/* comment */` in the middle of a line (it splits the line), and `//`
in a line (as in Ink, the rest is a comment, links too).

`texlua game/stealth/scripts/test_ink.lua` reads every branch of the story and tests the loader.

## Opening cinematic

Eight verses over moving paper collages, about a minute. Esc or Enter, held or pressed twice, skips.

- `sequences/opening.seq.json`: the words, timing and motion. Markers `v1` to `v8`, `title` and `end`
  start each part, so moving one moves everything in it.
- `scripts/opening.lua`: the clip types and the skip. `Opening:leave()` is the only way out, to the
  start menu (`NEXT_SCENE`).
- `tools/gen_opening_art.py`: draws `ui/opening/` and writes `ui/opening.rml` with the layout (a few
  minutes, standard library only). `tools/build_opening.py` writes `scenes/opening.scene.json`.

Test runs (`RTX_TEST_SCRIPT`) skip it and the menu (`RTX_MENU=1` keeps the menu); `RTX_CINEMATIC=1` shows it anyway and `RTX_CINEMATIC=0`
turns it off. `RaidOpening.injected.CineConfirm = true` presses Enter from a test script.

## Start menu

Continue (the slot saved last), New Game (pick one of three slots; a used one asks before it is
overwritten), Load Game (the slots with chapter, level, HP, skills, fights won, time played and date, and
"Delete a Save"), Chapters (played without saving), Settings (master, music and effects volume, look speed, mouse speed) and Quit,
by mouse, keys or a pad. `scripts/menu.lua` and `ui/menu.rml`; `tools/build_menu.py` writes its scene.

## Saves

`scripts/save.lua` keeps `slot1.sav` to `slot3.sav` and `settings.cfg` in `%LOCALAPPDATA%\TheRaid`, each
written beside itself and then swapped in. A slot has the chapter, level and XP, fights won, time played,
replies picked, Ink variables and whether the game was finished. It saves as a chapter starts and after
every won fight, with a small "SAVING" mark.

Loading a slot puts you, after the chapter's opening card:

- at the chapter's start, if no fight has been won in it;
- else where the last fight you won began, with every warden where they were then and the beaten ones asleep;
- else, with the boss beaten, at the start of the closing conversation.

R and losing a fight restart the chapter (XP is kept), and save that. The card's 1 - 4 and the debug
panel's chapter jumps stop saving until a slot is picked again from the menu.

A damaged file, or one of a later version, is shown as such and can be deleted or written over. The single
`save.lua` of earlier versions becomes slot 1 the first time the game runs from the folder which has it.

`RTX_SAVE_DIR` names another save folder. Without it, test runs (`RTX_TEST_SCRIPT`) read and write none,
and `RTX_NO_SAVE=1` reads but never writes.

## Portraits

A conversation's line is a strip torn from a page (bone paper, ink type, sized by the screen), pinned up
on two chains with the speaker's name cut in iron; replies are dark strips under it, picked with 1 and 2.
Whoever speaks has a paper cut-out (`ui/portraits.lua` places them and sizes the text): the player stands
on the left and the one they talk to on the right, the listener dimmed, and each name sits on its
portrait's side. They are found by the speaker's name as the HUD
shows it, so a new speaker needs a line in `PICTURES` there and a drawing in
`tools/gen_portrait_art.py`, which writes `ui/portraits/` (placeholders, standard library only;
`--sheet <file>` puts them side by side).

## Enemy lines

`barks.lua` holds what each enemy shouts when suspicious, alerted, searching, and at the opening,
low health, parry and defeat of a fight. `scripts/barks.lua` watches the wardens and the fight, and
`ui/scraps.lua` shows each line as a ransom note: scraps of paper, card and iron which burst from the
speaker's head and hold still there, clear of the strings, the commands, the cards and the player. Nothing
waits for them.

## Needed locally

`game/assets/` is not in git. The level needs `game/assets/models/player/player.fbx`, its textures
and `game/assets/materials/player/Akai_MAT.anim.rmat`.

## Placeholders and limits

- Everyone, wizard included, is the same model with a different tint. Walls and props are cubes.
- Extra character clips are picked up by file name from `game/assets/models/player/animations/`
  when `build_level.py` runs (`scripts/clips.lua`).
- Only the four lamps nearest the player cast shadows.
- Walking is blocked by boxes in Lua (`scripts/world.lua`), not by the physics engine.

## Music

Levels use `game/assets/music/{battle,boss,boss_final}.wav` and the exploration and menu tracks beside them
(kept out of git) when `tools/build_level.py` finds them. A copy without them has no exploration or fight
music (rhythm combat then keeps its own steady beat); only the victory loop is generated and committed.
ALUT reads WAV only, so convert MP3s with ffmpeg.

## Look

- `tools/gen_textures.py` makes the tiling albedo, normal and specular maps in `textures/surfaces/`
  (about half a minute, standard library only). `tools/build_level.py` picks a set per chapter
  (`THEMES`) and writes the materials. It runs the generator only if the folder is missing.
- Basic materials take `tiling` (repeats per metre, mapped from world space), `wetness` (how much water
  a floor holds) and `rim` (faint outline light for characters).
- Murky water stands in the grooves between tiles and in cracks, only on floors at height 0 whose material
  has `wetness` above 0. `gen_textures.py` marks where water can stand in the alpha of a floor's specular
  map (`Sheet.floor`); `basic_pixel_shader.hlsl` decides from the world position which stretches are full.
  Only water mirrors the sky, the lamps and (graphics setting "Floor reflections") a blurred, silted image of the
  world; the rest of the floor is dry and matte.
- `shaders/night_sky_pixel_shader.hlsl` draws the sky; `textures/night.dds` is only for reflections.
- `shaders/grade_pixel_shader.hlsl` is the grade per chapter, vignette, grain and colour split.
  `scripts/post.lua` drives it: stronger in fights, a jolt on each blow. `PostFx.toggle()`,
  `PostFx.setEnabled(false)` and `PostFx.impact(0.8)` work from Lua.
- Ambient occlusion (ASSAO, settings in `post_processing` of `tools/build_level.py`) runs before bloom and the
  grade, and grounds figures and props. Whether it runs, and at which quality (Low costs about half), is the
  player's graphics setting.
