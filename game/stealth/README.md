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
| Esc | Pause: resume, volumes, look and mouse speed, graphics, restart, main menu (fights too) |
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
anywhere), the debug panel and feedback. While exploring the mouse turns the camera. Fights are played on the
keys or the pad.

| The cursor is | When |
| --- | --- |
| Hidden and held | Exploring, and in a fight whenever there is nothing to click |
| Shown, kept inside the game's window | The opening card, conversations, lines and scenes of a fight that a click goes past |
| Shown and free | Start menu, pause, Graphics, debug panel, feedback |

Switching to another window always lets go of it. A resting cursor never takes the highlight from the keys or
the pad: it moves only as the mouse does. A click which brings the window back, or which is pressed on one
screen and let go on another (or in feedback or the debug panel), does nothing else.
The screens are in `scripts/mouse.lua`: an element with `hit="name:number"` can be pointed at.

## Game pad

XInput pads (Xbox and compatible) work everywhere the keyboard does, and can be plugged in or out at any
time; pulling out the pad in use pauses. Prompts and the keys of a fight show the pad's buttons while it was the
last thing used, and keys again after a key. The buttons of each action are in `scripts/input.lua`.

| Button | Exploring | Menus and dialogue | Fights |
| --- | --- | --- | --- |
| Left stick | Walk, as fast as it is pushed; click to run until you let go | Choose | |
| Right stick | Look | | |
| D-pad | | Choose and change | Left and right: choose a skill |
| A, X, B, Y | X: surprise attack | A confirm, continue, skip; B back, resume | A and Y: parry the down and up lines; X: cast |
| LB, RB | | | Choose a skill |
| RT | Run (hold) | | |
| Start | Pause: resume, volumes, look speed, restart level, main menu | | Pause |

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

A warden whose suspicion fills chases you and starts a fight when they reach you; a surprise strike starts one
too. Each chapter's goal is guarded by a boss. Winning puts the enemy to sleep; losing restarts the level.

A fight is a rally to the music. The enemy's song plays through; for two bars they throw blows along one or two
lines (up and down), then leave two bars quiet. Their blows follow the tune: whichever instrument leads those two bars. Their emblem (a shape to each kind of enemy and each boss) at their end of each line puts every blow on
it, each instrument they follow in its own way. A blow you have parried swooshes as it flies back, quicker and
higher the longer the rally runs. Only a perfect parry (within 70 ms) counts: it sends the blow back, and one the
enemy throws back again is a rally, each exchange worth more. One press takes every blow landing on that line at
the same moment. What you have in the air (a return, or a skill's projectile) smashes a blow it crosses on the same
line if it is the faster of the two, and flies on. The smashed blow keeps coming as a hollow ghost note which does no
harm: a perfect press on it counts as a parry for the ether and the meter, though nothing flies back, and missing it
costs nothing. The press which sends a blow back also plays a ghost on its line within 0.14 s of that blow.

Parries and ghost notes fill the ether meter, one each, to 10; a hit takes a quarter of it. One skill is always chosen
(Fire at the start) and is cast from the ether with Space, on the beat: within 70 ms of it in full, within 140 ms at
60 %, and further off it fizzles and the ether is spent all the same. Without the ether for it nothing is spent, nor for Mend at full health. The chosen skill's row wears the key
while it can be cast.

| | Keyboard | Pad |
| --- | --- | --- |
| Parry the down, up line | Down, Up arrows | A, Y |
| Cast the chosen skill | Space | X |
| Choose a skill (cost): Fire (5; 30 damage), Lightning (10; 70), Ward (3; stops 3 blows), Mend (4; heal 50), Drain (4; 15 and heal 20) | W or A: up the list; S or D: down | LB and RB, d-pad left and right |
| Shift the timing | `[` and `]` | |

You have 300 HP in every fight. An enemy fights at a level, which sets the lines in play, how close the blows come
and how often they throw yours back:

| Enemy | Level | HP (chapters 1 to 4) |
| --- | --- | --- |
| Apprentice | 1 Novice: one line | 240, 276, -, 360 |
| Ward Caster | 2 Duelist: two lines | -, 345, 405, 450 |
| Warden | 3 Magus: two lines, heavy blows (4 Warden in chapters 3 and 4: twin blows, on both lines at once, too) | 300, 345, 405, 450 |
| Bosses | 4 | 900, 1125, 1350, 1500 |

Patrols are fought to `battle.wav`, the first three bosses to `boss.wav` and Balthazar to `boss_final.wav`. A song
which runs out goes to whoever has the greater share of their health left. Numbers: `battle/data.lua` (enemies,
chapters) and `battle/rally_data.lua` (levels, skills, tuning); rules: `battle/rally_rules.lua`; `battle/view.lua`
stages the fight, with `battle/rally_view.lua` (sound, time, presses, lanes) and `battle/rally_stage.lua` (blows,
effects). Without the local track the fight runs on the chart in silence.

What the enemy throws is `battle/rally_charts.lua`, timings only, written by `tools/gen_rally_charts.py` from the
song's stems and the beat mapper's drum saves (`tools/beatmaps/`): after changing a combat track, run
`python game/stealth/tools/gen_beatmaps.py` and then that. "Beat latency" in the debug panel is taken off every
press, for a slow screen or keyboard (the sound device's own delay is already counted). F1 also overrides the
enemy's level and sets what they play, the kick lift and the sizes of the hit effects and the orbs' aura; a small
example beside the panel shows the setting under the cursor. Tests: `texlua battle/test_rally.lua` from
`game/stealth`, and in the game `tools/testing/rally_test.lua`.

A fight with a warden is never staged where you happen to meet them. Each chapter has two or three combat
hubs ("hubs" in `levels/chN_*.py`): open floors, marked by an inlay, with room for the fighters and every
camera shot. The nearest one is used (one in sight of where it started if possible), behind a quick shutter
(`scripts/shutter.lua`); afterwards you are back where you were and the warden sleeps where they stood.
`build_level.py` checks that nothing stands in a hub; `battle/arenas.lua` lists them for the fight.

The camera breathes with you (debug panel "Combat camera breathing").

Each boss is fought on a stage of its own: the Waking Ward in a circle of rune stones, Ysolde in her
study of experiments, Tamsin in the burnt training yard and Balthazar in the Diamond's vault. The set
folds up as the fight starts and folds away at the end.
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

### Health and damage

Health is an upright bar cut into blocks, with its owner's name on a slab under it and no numbers. It is to scale: its
height is its owner's greatest health, so yours is short, on the far left, and a boss's towers on the right. The ether
meter stands inside yours, by your cursors, with a mark across it at the chosen skill's cost; a skill which cannot be
paid for is dim in the list (`battle/ui.lua`).
Damage floats up as a bare number, no words: its size, and for hard blows a black slab, a
knock and for the hardest a second copy in an accent and a flash, tell how hard it was (`TIERS` there, by the
health it took: 9, 18 and 35 and up).

### Hype meter

In the top right corner. Perfect parries fill it (a ghost note played counts as one), a blow let through costs the level's bar, and it lasts for the
fight. It multiplies the damage you deal and take (`Data.hype` in `battle/data.lua`):

| Level | Perfects and ghosts | Damage |
| --- | --- | --- |
| WARMING UP | 0 | x1 |
| VIBING | 2 | x1.2 |
| GROOVING | 4 | x1.4 |
| LOCKED IN | 6 | x1.6 |
| SOARING | 8 | x1.8 |
| BLAZING | 10 | x2 |
| HELL YEA! | 11 | x2.2 |
| ETHEREAL | 12 | x3.3 |

ETHEREAL takes 12 with nothing let through; a miss there drops one level. Lower down a miss drains the level's
bar, and a level is lost only by missing on an empty one (`Data.meter` in `battle/rally_data.lua`).

The level's name shows, and under it what the level does to your blows ("1.6x Damage!"; nothing at x1); the
way to the next level is not on screen. The name
tells how strong the meter is by itself: every level is bigger, leans further and stands on a hotter accent. It
cuts in letter by letter, and from SOARING up its backing copy is knocked out now and then, oftener the higher
(`battle/hype_names.lua`, `battle/hype_view.lua`).

Each level sharpens the colours; ETHEREAL turns the combat UI purple and white, all but the health
bars. A collage of torn paper, iron thorns and chain lies round the screen under the rest of the
UI and closes in a step with every level (2.6% of the screen's height at the bottom level, 10.7% at HELL YEA).
At ETHEREAL it draws back out and the fight's soft vignette turns purple in its place. It eases, falls back on a
miss and leaves with the fight (`battle/hype_view.lua`, art by `ui/gen_art.py`; `TOP_FRAME` in `ui/build.py`
brings the frame back at ETHEREAL, in purple). Rule in `battle/hype.lua`; the levels' colours are made by
`ui/build.py` (after a palette change also run `ui/gen_rally.py`).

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

    $env:RTX_SEQUENCE = "game/stealth/sequences/intro_boss.seq.json"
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
low health, parry and defeat of a fight. `scripts/barks.lua` watches the wardens and the fight. While you
explore, `ui/scraps.lua` shows each line as a ransom note: scraps of paper, card and iron which burst from the
speaker's head and hold still there. In a fight it is a slanted black slab at the bottom middle, under the lanes
and between the health bars (`ui/subtitle.lua`, `#bark` in `ui/build.py`). Nothing waits for them.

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
music (a fight is then played on its chart in silence); only the victory loop is generated and committed.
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
