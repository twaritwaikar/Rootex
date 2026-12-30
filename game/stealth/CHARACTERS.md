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

## Clip names

A clip is named after its file in `animations/combat/`, first letter lower case. Play it with
`Anim.loop(model, name, fade, speed)` or `Anim.once(...)`.

- Crouch: `standToCrouch`, `crouchToStand` (once), `crouchWalk`, `crouchWalkBack`, `crouchWalkLeft`,
  `crouchWalkRight` (loops, in place). Crouched idle is the older `crouch`.
- Moving in a fight: `combatForward`, `combatBack`, `combatLeft`, `combatRight`, `weaponIdle` (loops).
- Attacks (once): `stab`, `reverseStab`, `doubleStab`, `thrustSlash`, `slashDown`, `slashSide`,
  `slashBackhand`, `spinSlash`, `tripleSlash`, `swordCombo`, `shieldSlash`, `greatSlash`,
  `spearThrust`, `leapSlash`, `spartaKick`.
- Spells (once): `staffBlast`, `groundSpell`, `sweepSpell`.
- Running: `sprint`, `fastRun` (in place), `sprintTravel`, `fastRunTravel` (with root travel, only for
  measuring). `Anim.loop(PlayerModel, "run", ...)` plays `sprint` and converts the speed.

Enemies with their own model also map `idle`, `walk`, `run`, `jump` to clips, so existing scripts work.

## Weapon attacks

`scripts/anim.lua` (`STRIKES`) swaps `attack`, `heavy` and `assassinate` for the clip which suits the
character's weapon, and rescales the speed so the measured contact frame lands where callers expect it:
they fit `fitFactor` 0.45 of the clip into the time left before the hit. Keep 0.45 in the attack
sequences. A `run` asked for right after a strike is ignored, so the approach can't cut off the swing.
Weapons sit on the `RightHand` bone (the one the clips swing); the meshes are drawn mirrored.

## Engine API (Lua)

`entity.animatedModel`:

- `transition(clip, seconds)`: cross-fade; the clip being left keeps playing while it fades.
- `transitionSynced(clip, seconds)`: the same, entering the new clip at the same point of its cycle.
- `getBonePosition(node)`: world position of a skeleton node (`"Hips"`, `"RightHand"`), or nil.
- `setFootIK(bool, floorHeight)`: planted feet stay put on a flat floor and the hips sink when a leg can't
  reach. `anim.lua` turns it off for clips which leave the floor.
- `setLookTarget(point)` / `clearLookTarget()`: spine and head turn towards it.
- `reachFor(point, stopShort, lead, release)`: pulls the right hand towards a point for one blow.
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

`scripts/anim.lua` swaps the player's run for the sprint clip, breaks into it in 0.14 s and out in
0.18 s. `scripts/sprint.lua` (run by `actor.lua` on PlayerModel) widens the view while sprinting and
puffs dust on each footfall. Camera bob or pull-back would belong in `raid.lua`'s follow camera.

## Hooked up and not

Crouch is wired in `scripts/crouch.lua` (transitions and `crouchWalk*`). Not yet used: the `combat*` movement
clips, and weapon upgrades (`dofile("game/stealth/scripts/gear.lua").setTier(1..3)`).
