"""Audio child scenes for a level root: one "Audio" group holding a voice per sound and a track per music loop.

entities(ctx) returns a list of scene dicts. ctx.next_id() must return a unique scene ID.
The WAVs come from tools/gen_audio.py. Played through game/stealth/battle/sfx.lua.
Keep VOICES in step with the table of the same name there.
"""
import array
import os
import wave

AUDIO = "game/stealth/audio"

# name -> (voices, WAV variants, volume). Voices let a sound overlap itself.
VOICES = {
    "ui_move": (3, 1, 0.8), "ui_select": (2, 1, 0.8), "ui_back": (2, 1, 0.8), "menu_select": (2, 1, 0.8),
    "dialogue_tick": (3, 1, 0.45), "dialogue_next": (2, 1, 0.7), "dialogue_speaker": (2, 1, 0.8),
    "swing": (4, 4, 0.8), "enemy_heavy": (2, 1, 0.9), "hit_light": (4, 4, 0.85), "hit_heavy": (2, 1, 0.9),
    "crit": (2, 1, 0.95), "break": (2, 1, 1.0), "parry": (3, 1, 0.9), "dodge": (3, 3, 0.9),
    "perfect": (2, 1, 0.8), "missed": (2, 1, 0.8), "spell": (2, 1, 0.85), "snuff": (2, 1, 0.85),
    "blast_shadow": (2, 1, 0.9), "blast_blood": (4, 2, 0.9), "heal": (2, 1, 0.8), "eclipse": (1, 1, 1.0),
    "stone_slam": (2, 1, 1.0), "ward_blast": (3, 1, 0.9), "magic_bolt": (4, 1, 0.8), "beam_blast": (2, 1, 0.9),
    "starfall": (6, 3, 0.85), "hurt": (4, 4, 0.9), "hurt_apprentice": (2, 2, 0.85), "hurt_warden": (2, 2, 0.85),
    "hurt_caster": (2, 2, 0.85), "hurt_ward": (2, 2, 0.9), "hurt_balthazar": (3, 3, 0.85), "hurt_ysolde": (3, 3, 0.85), "hurt_tamsin": (2, 2, 0.85),
    "body_fall": (1, 1, 0.9), "attack_light": (3, 3, 0.8), "attack_heavy": (3, 3, 0.9), "spell_cast": (3, 3, 0.75),
    "ambush": (1, 1, 0.95), "alert": (2, 1, 0.8), "detected": (1, 1, 0.8),
    "chasing": (1, 1, 0.6), "caught": (1, 1, 0.9), "footstep": (3, 3, 0.55),
    "footstep_run": (3, 3, 0.55), "sleep": (2, 1, 0.8), "victory": (1, 1, 0.9),
    "defeat": (1, 1, 0.9),
    # a parried blow in flight, by how many times it has been parried (battle/rally_stage.lua)
    **{"swoosh%d" % n: (2, 1, 0.8) for n in range(1, 6)},
}
LOOPING = ("chasing",)
# The fight's parry sounds, per combat track: only those installed (tools/gen_rhythm_sfx.py --install) get voices.
KEY_TRACKS = ("battle", "boss", "boss_final")
KEY_NAMES = ("parry", "connect", "boom")
KEY_VOICES, KEY_VOLUME = 3, 0.85
# Names without a synthesised WAV of their own: (stand-in in game/stealth/audio, its variants). Without
# the local sample the stand-in plays; None leaves the sound out.
FALLBACK = {
    "menu_select": ("ui_select", 1), "missed": ("ui_back", 1), "enemy_heavy": ("swing", 3),
    "blast_shadow": ("spell", 1), "blast_blood": ("hit_light", 3), "stone_slam": ("hit_heavy", 2),
    "ward_blast": ("spell", 1), "magic_bolt": ("spell", 1), "beam_blast": ("spell", 1),
    "starfall": ("hit_heavy", 2), "hurt_apprentice": ("hurt", 1), "hurt_warden": ("hurt", 1),
    "hurt_caster": ("hurt", 1), "hurt_ward": ("hurt", 1), "hurt_balthazar": ("hurt", 1),
    "hurt_ysolde": ("hurt", 1), "hurt_tamsin": ("hurt", 1),
    "body_fall": ("hit_heavy", 2), "attack_light": (None, 0), "attack_heavy": (None, 0),
    "spell_cast": (None, 0), "detected": ("alert", 1), "chasing": (None, 0),
    "footstep_run": ("footstep", 3),
    "swing": ("swing", 3), "hit_light": ("hit_light", 3), "dodge": ("dodge", 1), "hurt": ("hurt", 1),
}
# Footsteps are picked by the chapter's floor: planks, flagstone and marble are "tile", broken ground "ground"
SURFACE = {"ch3_weak_island": "ground"}
# a fight has no track here: it plays its own song (battle/rally_view.lua)
TRACKS = ("explore", "victory", "victory_boss")
# The jingles play once; a boss's is another take
ONCE = ("victory", "victory_boss")
# Licensed tracks, kept out of git (game/assets is ignored). Without one there is no such music; only the
# victory jingle is generated (tools/gen_music.py) and stands in.
LOCAL_MUSIC = "game/assets/music"
# Downloaded samples (credits: game/stealth/audio/CREDITS.md) stay out of git too, and likewise
# replace the synthesised WAV of the same name, which tools/gen_audio.py never writes there.
LOCAL_SFX = "game/assets/sfx"
ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))))


def _music_path(level_id, name):
    wanted = [name]
    if name == "victory_boss":
        wanted = ["victory_2", "victory"]
    # The menu plays its own track in place of the exploration loop; each chapter may have its own too
    if name == "explore":
        chapter = {"opening": "menu", "menu": "menu", "raid": "explore_ch1", "study": "explore_ch2",
                   "ch3_weak_island": "explore_ch3", "ch4_diamond": "explore_ch4"}.get(level_id)
        if chapter:
            wanted.insert(0, chapter)
    for candidate in wanted:
        path = "%s/%s.wav" % (LOCAL_MUSIC, candidate)
        if os.path.exists(os.path.join(ROOT, path)):
            return path
    return "%s/music_victory.wav" % AUDIO if name in ONCE else None


def _sound_path(level_id, name, variant):
    """The local sample of this variant (1 up), else the committed stand-in; None when there is neither."""
    stem = name
    if name in ("footstep", "footstep_run"):
        stem = "%s_%s" % (name, SURFACE.get(level_id, "tile"))
    path = "%s/%s_%d.wav" % (LOCAL_SFX, stem, variant)
    if os.path.exists(os.path.join(ROOT, path)):
        return path
    stand_in, variants = FALLBACK.get(name, (name, VOICES[name][1]))
    if stand_in is None:
        return None
    return "%s/%s_%d.wav" % (AUDIO, stand_in, (variant - 1) % variants + 1)


def _size(path):
    """How big a cry is: its energy, so both how loud and how long (16-bit WAV)."""
    with wave.open(os.path.join(ROOT, path), "rb") as clip:
        samples = array.array("h", clip.readframes(clip.getnframes()))
        return sum(s * s for s in samples) / (clip.getnchannels() * clip.getframerate())


def _paths(level_id, name, variants):
    """The WAV of each variant. Those of the cries are ordered soft to big: battle/sfx.lua picks by damage."""
    paths = [_sound_path(level_id, name, i + 1) for i in range(variants)]
    if name.startswith("hurt"):
        paths.sort(key=_size)
    return paths


def _v3(x, y, z):
    return {"x": x, "y": y, "z": z}


def _scene(ctx, name, components, children=None):
    return {
        "ID": ctx.next_id(),
        "name": name,
        "importStyle": 0,
        "sceneFile": "",
        "pause": True,
        "settings": {"camera": 1, "listener": 1, "inputSchemes": {}, "preloads": [], "startScheme": ""},
        "entity": {"components": components},
        "children": children or [],
    }


def _transform():
    return {"position": _v3(0, 0, 0), "rotation": {"x": 0, "y": 0, "z": 0, "w": 1}, "scale": _v3(1, 1, 1)}


def _sound(ctx, name, kind, path, volume, looping, bus):
    return _scene(ctx, name, {
        "TransformComponent": _transform(),
        kind: {"audio": path, "volume": volume, "isLooping": looping, "isAttenuated": False,
               "playOnStart": False, "bus": bus},
    })


def entities(ctx):
    sounds = []
    for name, (voices, variants, volume) in VOICES.items():
        paths = _paths(ctx.level["id"], name, variants)
        for i in range(voices):
            path = paths[i % variants]
            if path:
                sounds.append(_sound(ctx, "Sfx_%s_%d" % (name, i + 1), "ShortMusicComponent", path, volume,
                                     name in LOOPING, "SFX"))
    for track in KEY_TRACKS:
        for key in KEY_NAMES:
            name = "key_%s_%s" % (track, key)
            path = "%s/%s.wav" % (AUDIO, name)
            if os.path.exists(os.path.join(ROOT, path)):
                # voice i plays the variant <name>_i.wav if the take has one, and the voices play in turn
                for i in range(KEY_VOICES):
                    variant = "%s/%s_%d.wav" % (AUDIO, name, i + 1)
                    sounds.append(_sound(ctx, "Sfx_%s_%d" % (name, i + 1), "ShortMusicComponent",
                                         variant if os.path.exists(os.path.join(ROOT, variant)) else path,
                                         KEY_VOLUME, False, "SFX"))
    for name in TRACKS:
        path = _music_path(ctx.level["id"], name)
        if path:
            sounds.append(_sound(ctx, "Music_" + name, "MusicComponent", path, 0.0, name not in ONCE, "Music"))
    return [_scene(ctx, "Audio", {"TransformComponent": _transform()}, sounds)]
