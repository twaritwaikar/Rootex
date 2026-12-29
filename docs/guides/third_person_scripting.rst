Third person scripting
======================

Mouse look
----------

.. code-block:: lua

    RTX.SetMouseCaptured(true)          -- hide the cursor and lock it to the window centre
    local captured = RTX.IsMouseCaptured()
    local delta = RTX.GetMouseDelta()   -- RTX.Vector2, pixels this frame, x right, y down

Capture is released while the game window is not focused, and restored when it is. The delta is (0, 0) when not captured.
The request lasts until ``RTX.SetMouseCaptured(false)``, even across scene loads.

Raycast
-------

.. code-block:: lua

    local hit = RTX.Raycast(from, to, ignoreScene) -- ignoreScene may be nil
    if hit then
        print(hit.scene.name, hit.distance, hit.point.x)
    end

Returns the closest collider between the two points, or nil. Triggers are skipped, as are the colliders of ``ignoreScene``
itself (not of its children) and colliders whose collision mask excludes ``Player``.

Moving characters
-----------------

* A collider only moves by velocity if it has ``"isMoveable": true``. Set ``"angularFactor"`` to zero to keep a capsule upright.
* ``entity.capsuleCollider.velocity = RTX.Vector3(x, y, z)`` moves it. Keep the current ``velocity.y`` to let gravity act.
* Physics overwrites the position and rotation of a moveable body's transform. Teleport with ``entity.capsuleCollider:translate(offset)``,
  and turn a character by rotating a child scene which holds the model.
* ``transform:setRotation(yaw, pitch, roll)`` takes radians. Yaw turns about +Y; local +Z faces (sin yaw, 0, cos yaw).
* ``transform.position`` returns a copy, so assign a whole ``RTX.Vector3`` to it.

Animation
---------

``entity.animatedModel:transition(name, seconds)`` does nothing if ``name`` is already playing, and replays it if it has ended.
It does not start a stopped model: call ``play()`` or set ``"isPlayOnStart": true``. Looping needs ``"animationMode": 1``.
