"""The entity which drives the post processing with the flow of the game (scripts/post.lua)."""


def entities(ctx):
    return [ctx.scene("PostFx", {"TransformComponent": ctx.transform()}, script="game/stealth/scripts/post.lua")]
