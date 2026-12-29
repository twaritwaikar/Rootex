=================
Using Audio Buses
=================

An audio bus is a named volume group. Each MusicComponent and ShortMusicComponent plays on one bus, so a whole group of sounds can be turned down, muted or faded at once.

The buses **Master**, **Music** and **SFX** always exist. The final gain of a sound is::

   component volume * bus volume * Master volume

A muted bus counts as volume 0. A component which names a bus that does not exist is only affected by Master, and a warning is logged.

MusicComponent uses **Music** and ShortMusicComponent uses **SFX** unless told otherwise.

Setting up
----------

Starting volumes and extra buses go in the settings of the AudioSystem, in the application settings JSON file:

.. code-block:: json

   "AudioSystem": {
       "buses": {
           "Music": { "volume": 0.8, "muted": false },
           "Voice": { "volume": 1.0 }
       }
   }

The bus of a component is chosen from the **Bus** dropdown in the inspector, or with the ``bus`` key in the scene file:

.. code-block:: json

   "MusicComponent": {
       "audio": "rootex/assets/ball.wav",
       "bus": "Music",
       "volume": 0.5
   }

Each bus also has a volume slider and a mute checkbox in the AudioSystem panel of the editor.

Scripting
---------

.. code-block:: lua

   local audio = RTX.Systems.Audio()

   audio:addBus("Voice")
   audio:setBusVolume("SFX", 0.5)
   audio:setBusMuted("Voice", true)
   -- Fade the music out over two seconds
   audio:fadeBus("Music", 0.0, 2000)

   print(audio:getBusVolume("SFX"), audio:isBusMuted("Voice"), audio:hasBus("Music"))
   for i = 1, #audio:getBusNames() do
       print(audio:getBusNames()[i])
   end

Inside an entity script, the components can be changed too:

.. code-block:: lua

   entity.shortMusic:setBusName("Voice")
   entity.shortMusic:setVolume(0.7)
   entity.shortMusic:play()

Setting a bus volume while the bus is fading cancels the fade.
