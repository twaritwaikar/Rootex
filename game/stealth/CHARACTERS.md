# Characters, weapons, clips and first person

## Assets

Mixamo downloads live under `game/assets/` (git-ignored, keep it that way):

- `models/characters/<name>/<name>.fbx`: `castle_guard`, `paladin`, `nightshade`, `ganfaul`, `vampire`,
  `warrok`. After downloading one, run `python game/stealth/tools/extract_character_textures.py`
  (the engine can't read the textures embedded in the FBX).
- `models/player/animations/combat/*.fbx`: retargeted onto any Mixamo rig by the engine.

Weapon meshes are generated: `python game/stealth/tools/gen_weapons.py` writes `models/weapons/` and
`materials/weapon_*.basic.rmat`. `tools/character_entities.py` decides who wears and holds what.
Run `python game/stealth/tools/build_level.py` after changing either.

| Who | Model | Weapon |
| --- | --- | --- |
| Player | Akai | dagger tier 1 iron shiv, 2 crimson fang, 3 umbral blade |
| Wardens (in turn) | castle_guard, paladin, castle_guard | spear, mace, sword |
| Boss by chapter | warrok, nightshade, vampire, ganfaul | axe, twin daggers, rapier, staff |
| Npc | the model of whoever speaks first | none |

## Victory routines

`game/assets/models/player/animations/dance/` holds Mixamo's "Breakdance Pack", "Shuffling" and "Butterfly
Twirl", downloaded for the Akai rig (FBX Binary, 30 fps, without skin). Licence: Mixamo's, royalty free in games
including commercial ones; the files themselves may not be passed on, so they stay local. `tools/gen_victory.py`
(run by Blender, headless) joins them into `dance/routines/victoryFlair|victorySpin|victoryShuffle.fbx`, one
clip each, lasting `HIT` seconds with the closing pose at the end. Run `build_level.py` after it.

## Clip names

A clip is named after its file in `animations/combat/`, first letter lower case. Play it with
`Anim.loop(model, name, fade, speed)` or `Anim.once(...)`.

- Crouch: `standToCrouch`, `crouchToStand` (once), `crouchWalk`, `crouchWalkBack` (loops, in place).
  Crouched idle is the older `crouch`. `crouchWalkLeft` and `crouchWalkRight` are not used: they cross
  the legs; sideways and diagonal steps turn the legs under the torso instead.
- Moving in a fight: `combatForward`, `combatBack`, `combatLeft`, `combatRight`, `weaponIdle` (loops).
- Attacks (once): `stab`, `reverseStab`, `doubleStab`, `thrustSlash`, `slashDown`, `slashSide`,
  `slashBackhand`, `spinSlash`, `tripleSlash`, `swordCombo`, `shieldSlash`, `greatSlash`,
  `spearThrust`, `leapSlash`, `spartaKick`.
- Spells (once): `staffBlast`, `groundSpell`, `sweepSpell`.
- Running: `sprint`, `fastRun` (in place), `sprintTravel`, `fastRunTravel` (with root travel, only for
  measuring). `Anim.loop(PlayerModel, "run", ...)` plays `sprint` and converts the speed.

Enemies with their own model also map `idle`, `walk`, `run`, `jump` to clips, so existing scripts work.

## Moving and standing

`scripts/locomotion.lua` is the state machine of every character (idle, start, walk, run, stop, turn,
crouch and action states, with a transition table). Call `Locomotion.update` every frame with what the
character is doing; it picks the clips and matches their cadence to the ground speed. Speeds and stride
scales are in `config.lua`. `tools/testing/movement_test.lua` checks that feet don't slide or cross.

## Weapon attacks

`scripts/anim.lua` (`STRIKES`) swaps `attack`, `heavy` and `assassinate` for the clip which suits the
character's weapon, and rescales the speed so the measured contact frame lands where callers expect it:
they fit `fitFactor` 0.45 of the clip into the time left before the hit. Keep 0.45 in the attack
sequences. A `run` asked for right after a strike is ignored, so the approach can't cut off the swing.
Weapons sit on the `RightHand` bone (the one the clips swing); the meshes are drawn mirrored.

## Engine API (Lua)

`entity.animatedModel`:

- `transition(clip, seconds)`: cross-fade from the pose on screen (inertialization).
- `blend(clips, weights, seconds, cadence)`: looping clips together by weight, in step, `cadence` cycles a
  second. Call every frame.
- `getStride(clip)`: metres the clip walks in a cycle, measured from its feet. `setStrideScale(k)` lengthens
  the steps, `setOrientationWarp(radians)` turns the legs under the torso, `getStepCount()` counts footfalls.
- `getBonePosition(node)`: world position of a skeleton node (`"Hips"`, `"RightHand"`), or nil.
- `setFootIK(bool, floorHeight)`: a toe is held where it comes down for as long as the clip keeps that foot
  down, and steps (lifted) when it has to move. Flat floor only. `anim.lua` turns it off for clips which
  leave the floor.
- `setLookTarget(point)` / `clearLookTarget()`: spine and head turn towards it.
- `reachFor(point, stopShort, lead, release)`: pulls the right hand towards a point for one blow.
- `setPoseShift(offset)`, `setPoseTurn(bone, radians)`, `setPoseLimb(end, target, pole, along, thumb, curl, weight)`,
  `clearPose()`: choreography laid over the clip: the hips moved with the
  feet held, joints turned about the character's right, up and back axes, and hands or feet placed by IK.
- `setIKEnabled(bool)` / `isIKEnabled()`: all of the above and the leaning, for every model. The debug
  panel has the switch; `RTX_NO_IK=1` forces it off.

Looping clips which travel are played in place (the hips' steady horizontal motion is removed), since
the game does the moving. `Sprint.fbx` is such a clip.

`BoneAttachmentComponent` (`entity.attachment`): `setShown(bool)`, `isShown()`, `setBone(name)`,
`setOffset(position, rotationDegrees)`. The entity must be a child of the animated model's entity.

`PhysicsChainComponent` (`entity.chain`): `impulse(velocity)`, `reset()`, `setShown(bool)`, `getRoot()`, `getTip()`.
Its child entities are the segments (unit cubes). It is a string of Bullet bodies in a world of its own: the player and raycasts don't see it.

`entity.camera`: `getFoV()`, `setFoV(radians)`.

## Sprint

Exploring, the crouched run is the `sneak` clip (`locomotion.lua`, gait `crouchRun`). `anim.lua`'s swap of
the run for the sprint clip only shows in fights. `scripts/sprint.lua` (run by `actor.lua` on PlayerModel) widens the view while running and
puffs dust on each footfall. Camera bob or pull-back would belong in `raid.lua`'s follow camera.

## Hooked up and not

Exploring, the player is always crouched, with no crouch button: `raid.lua` passes `crouched` to
`locomotion.lua`, which plays `crouch` (idle), `crouchWalk` and, for Shift, `sneak` (there is no crouched run
clip). Fights have stances of their own. Not yet used: the `combat*` movement
clips, and weapon upgrades (`dofile("game/stealth/scripts/gear.lua").setTier(1..3)`).
