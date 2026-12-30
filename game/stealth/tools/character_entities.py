"""Characters, their weapons and whatever hangs on them. build_level.py calls apply() on every level.

Adds weapons and hanging straps to the player, and gives wardens and bosses their own Mixamo models and
weapons. The models are local downloads under
game/assets (see CHARACTERS.md); without them the enemies keep the player's model.
"""
import os

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", "..", ".."))
CHARACTERS = "game/assets/models/characters"
WEAPONS = "game/stealth/models/weapons"
MATERIALS = "game/stealth/materials"
SCRIPTS = "game/stealth/scripts"
ANIMATIONS = "game/assets/models/player/animations"

# Which material names each mesh of tools/gen_weapons.py uses
WEAPON_MATERIALS = {
    "dagger1": ["iron", "leather"],
    "dagger2": ["iron", "obsidian", "crimson", "gold", "silver"],
    "dagger3": ["iron", "obsidian", "violet", "silver"],
    "spear": ["wood", "iron", "silver", "crimson"],
    "sword": ["iron", "leather", "silver"],
    "mace": ["wood", "iron", "leather", "silver", "gold"],
    "staff": ["wood", "gold", "arcane"],
    "rapier": ["iron", "leather", "crimson", "gold", "silver"],
    "axe": ["wood", "iron", "leather", "silver"],
    "strap": ["leather"],
    "ribbon": ["crimson"],
    "guitar": ["iron", "obsidian", "crimson", "silver", "violet", "wood"],
}

# (model folder, weapon in the right hand, weapon in the left hand)
WARDENS = [("castle_guard", "spear", None), ("paladin", "mace", None), ("castle_guard", "sword", None)]
BOSSES = {1: ("warrok", "axe", None), 2: ("nightshade", "dagger2", "dagger2"), 3: ("vampire", "rapier", None),
          4: ("ganfaul", "staff", None)}
SPEAKERS = {"Ysolde": "nightshade", "Tamsin": "vampire", "Balthazar": "ganfaul"}


# The Mixamo characters are modelled in centimetres. Times the player's scale, this gives each a height
UNITS = {"castle_guard": 0.0107, "paladin": 0.0125, "nightshade": 0.0112, "vampire": 0.0105, "ganfaul": 0.0112,
         "warrok": 0.0085}
# Characters rigged without a little finger grip between the thumb and the first finger
NO_PINKY = ("castle_guard",)
# Their thumb joint lies along the hand rather than across it, so the weapon's frame is turned and moved from
# there into the fist: (position in metres, rotation in degrees), measured on the right hand
NO_PINKY_GRIP = ((-0.041, -0.027, 0.041), (69.6, -33.6, -72.8))


def clip(name):
    return "%s/%s.fbx" % (ANIMATIONS, name)


class Builder:
    def __init__(self, ctx):
        self.ctx = ctx

    def mesh(self, name, entity_components, shadows=True):
        entity_components["ModelComponent"] = {
            "resFile": "%s/%s.obj" % (WEAPONS, name),
            "materialOverrides": {"game/assets/materials/%s/%s.basic.rmat" % (name, m):
                                  "%s/weapon_%s.basic.rmat" % (MATERIALS, m) for m in WEAPON_MATERIALS[name]},
            "castShadows": shadows,
            "affectingStaticLights": self.ctx.lamp_ids,
        }
        return entity_components

    def held(self, name, weapon, side="Right", shown=True, fingers=True):
        """A weapon gripped in a hand: +Y out past the thumb, +Z towards the knuckles.

        `side` is the hand bone. The attack clips swing the "Right" one.
        """
        hand = side + "Hand"
        inward = -0.028 if side == "Right" else 0.028
        # every bone named here sits still in the hand, so the weapon doesn't swim as the fingers curl
        start, end, towards = ("Pinky1", "Index1", "Middle1") if fingers else ("Index1", "Thumb1", "Index1")
        position, rotation = ((inward, 0.0, 0.0), (0.0, 0.0, 0.0)) if fingers else NO_PINKY_GRIP
        components = self.mesh(weapon, {
            "TransformComponent": self.ctx.transform(),
            "BoneAttachmentComponent": {
                "boneName": hand,
                "alignFrom": hand + start,
                "alignTo": hand + end,
                "forwardTo": hand + towards,
                "originBones": [hand + start, hand + end, hand + ("Middle1" if fingers else "Index1"), hand],
                "position": self.ctx.v3(*position),
                "rotation": self.ctx.v3(*rotation),
                "scale": self.ctx.v3(1.0, 1.0, 1.0),
                "isShown": shown,
            },
        })
        return self.ctx.scene(name, components, script=SCRIPTS + "/actor.lua")

    def chain(self, name, segment, count, data):
        segments = [self.ctx.scene("%s%d" % (name, i + 1),
                                   self.mesh(segment, {"TransformComponent": self.ctx.transform()}, False))
                    for i in range(count)]
        return self.ctx.scene(name, {"TransformComponent": self.ctx.transform(), "PhysicsChainComponent": data},
                              segments, script=SCRIPTS + "/actor.lua")

    def player_gear(self):
        legs = [{"from": "LeftUpLeg", "to": "LeftLeg", "radius": 0.11},
                {"from": "RightUpLeg", "to": "RightLeg", "radius": 0.11},
                {"from": "Hips", "to": "Spine1", "radius": 0.13}]
        return [self.held("PlayerDagger%d" % tier, "dagger%d" % tier, shown=tier == 1) for tier in (1, 2, 3)] + [
            self.chain("PlayerBeltStrap", "strap", 7, {
                "boneName": "Hips", "anchor": self.ctx.v3(0.12, 0.04, -0.13), "segmentLength": 0.065,
                "width": 0.055, "tipWidth": 0.04, "thickness": 0.012, "damping": 0.99, "follow": 0.9,
                "side": self.ctx.v3(1, 0, 0), "colliders": legs}),
            self.chain("PlayerWristTail", "ribbon", 7, {
                "boneName": "LeftHand", "anchor": self.ctx.v3(0.02, 0.03, 0.02), "segmentLength": 0.05,
                "width": 0.028, "tipWidth": 0.012, "thickness": 0.006, "damping": 0.99, "follow": 0.9,
                "colliders": legs + [{"from": "LeftForeArm", "to": "LeftHand", "radius": 0.04}]}),
        ]

    def wear(self, model, folder, clips):
        """Swaps the model of a character scene for a Mixamo one. False if it isn't downloaded."""
        path = "%s/%s/%s.fbx" % (CHARACTERS, folder, folder)
        if not os.path.exists(os.path.join(ROOT, path)):
            return False
        component = model["entity"]["components"]["AnimatedModelComponent"]
        component["resFile"] = path
        component["materialOverrides"] = {}
        scale = model["entity"]["components"]["TransformComponent"]["scale"]
        for axis in scale:
            scale[axis] = round(scale[axis] * UNITS[folder], 6)
        # The names the scripts know as the player model's own clips
        animations = dict(clips)
        for name, file in (("idle", "combat/WeaponIdle"), ("walk", "Walk"), ("run", "Run"), ("jump", "Attack")):
            animations["Armature|" + name] = clip(file)
        component["extraAnimations"] = animations
        return True

def apply(ctx):
    """ctx: the level, its root scene's children, lamp_ids, clips and the helpers scene, transform and v3."""
    build = Builder(ctx)
    named = {child["name"]: child for child in ctx.children}

    def model_of(actor):
        return next((c for c in named[actor]["children"] if c["name"] == actor + "Model"), None) if actor in named else None

    def arm(model, weapon, off_hand):
        owner = model["name"][:-len("Model")]
        fingers = not any(name in model["entity"]["components"]["AnimatedModelComponent"]["resFile"] for name in NO_PINKY)
        model["children"].append(build.held("%sWeapon_%s" % (owner, weapon), weapon, fingers=fingers))
        if off_hand:
            model["children"].append(build.held(owner + "OffHand", off_hand, "Left", fingers=fingers))

    # Out of thin air after a won fight (battle/victory.lua), which shows it by scaling it up
    guitar = build.mesh("guitar", {"TransformComponent": ctx.transform()})
    guitar["ModelComponent"]["isVisible"] = False
    ctx.children.append(ctx.scene("Guitar", guitar, script=SCRIPTS + "/actor.lua"))

    player = model_of("Player")
    player["children"].extend(build.player_gear())

    number = 1
    while model_of("Warden%d" % number):
        folder, weapon, off_hand = WARDENS[(number - 1) % len(WARDENS)]
        model = model_of("Warden%d" % number)
        build.wear(model, folder, ctx.clips)
        arm(model, weapon, off_hand)
        number += 1

    folder, weapon, off_hand = BOSSES[ctx.level["chapter"]]
    boss = model_of("Boss")
    if boss and build.wear(boss, folder, ctx.clips):
        arm(boss, weapon, off_hand)
    npc = model_of("Npc")
    speaker = ctx.level["dialogue"]["start"]["speaker"]
    if npc and speaker in SPEAKERS:
        build.wear(npc, SPEAKERS[speaker], ctx.clips)
