Sequencer
=========

The sequencer plays timelines which are authored as ``*.seq.json`` files. A sequence is a list of clips; what a clip does is decided by a Lua handler registered for its type. The core is in ``rootex/core/sequencer``.

File format
-----------

.. code-block:: json

    {
      "version": 1,
      "markers": { "impact": 0.6, "end": 1.4 },
      "clips": [
        {
          "track": "hero",
          "type": "slide",
          "at": "impact",
          "offset": -0.32,
          "duration": 0.32,
          "ease": "into",
          "when": "heavy",
          "hold": false,
          "params": { "role": "hero", "to": "$reach" }
        }
      ]
    }

* ``markers``: named numbers. A number with the same name in the ``Play`` parameters replaces the default. ``end``, if present, is the minimum length of the sequence.
* ``track``: lane name for editors.
* ``type``: name of the handler.
* ``at``: seconds or a marker name. ``offset`` is added to it, and the result is clamped to 0 or more.
* ``duration``: seconds or a marker name, 0 (instant) by default.
* ``ease``: ``linear`` (default), ``out`` (1-(1-t)^3), ``into`` (t^3) or ``smooth`` (smoothstep).
* ``when``: run only if this parameter is truthy, or falsy with a leading ``!``. Checked when the clip is reached.
* ``hold``: the sequence clock stops at this clip until ``resume()``.
* ``params``: passed to the handler. A string ``"$name"``, at any depth, is replaced by the ``Play`` parameter ``name`` when the clip starts.

Lua API
-------

.. code-block:: lua

    RTX.Sequencer.Register("slide", {
        start  = function(ctx, clip) end,
        update = function(ctx, clip, t, raw) end, -- t is eased, raw is linear, both 0..1
        finish = function(ctx, clip) end,
    }) -- all optional, registering again replaces

    local seq = RTX.Sequencer.Play("game/stealth/sequences/strike.seq.json", params)
    seq:update(deltaSeconds) -- returns false once finished
    seq:resume()
    seq:jump("impact")       -- marker name or seconds
    seq:stop()
    seq:isHeld() seq:time() seq:isDone()

``ctx`` is the ``params`` table itself. ``clip`` has ``type``, ``track``, ``params``, ``duration`` (seconds) and ``data``, an empty table private to this run of the clip.

Timing rules
------------

* Nothing runs inside ``Play``. Clips at time 0 start in the first ``update``; ``seq:update(0)`` starts them right away.
* A clip with a duration gets ``update`` once every ``seq:update`` call while running (also when ``dt`` is 0), with the last call at ``raw == 1``, then ``finish``. An instant clip gets ``start`` then ``finish``.
* A large ``dt`` runs every clip in time order. Running clips are brought up to date before a later clip starts, so ``update`` can be called more than once in one frame.
* At equal times, ending clips finish before new clips start. Otherwise file order decides.
* A hold takes effect at its clip: clips at the same time but later in the file wait for ``resume()``. An instant hold clip is started and finished before the clock stops. ``resume()`` may be called from inside ``start``. Nothing is updated while held, and ``update`` returns true.
* ``jump`` releases a hold. Running clips are finished (``update`` with 1, then ``finish``), clips before the new time are not run, and clips at or after it run again, also after jumping backwards.
* ``stop`` calls no handlers.
* The sequence is finished when every clip has been reached, none is running, nothing is held and the ``end`` marker has passed.

Errors and reloading
--------------------

Handler errors are printed as warnings and the sequence continues. A failing ``update`` is not called again for that run of the clip. A clip type without a handler warns once.

``Play`` reads a file again when its modification time has changed; sequences which are already running keep the old version. If the file cannot be parsed, the last good version is used. If there is none, the returned sequence is already done.

A finished or stopped sequence releases ``ctx``, so it is safe to store the sequence in it (``params.seq = RTX.Sequencer.Play(path, params)``). A sequence which is dropped while still running must not be referenced from its own ``ctx``, or call ``stop()`` first, else it is never collected.
