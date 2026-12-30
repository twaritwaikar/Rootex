// Chapter 1, The Raid: Ysolde catches you at her door.
// Read when the conversation starts: save, then start the game (or press R) to see a change.
// How to write lines, choices and conditions: "Story (Ink)" in game/stealth/README.md.
// "# beat: name" plays the staging at that marker of sequences/dialogue_raid.seq.json.

-> capture

=== capture ===
Ysolde: Quietly done! Did you think a ward stone never wakes? # beat: start
You: I can't move. Let go of me, wizard! # beat: defiance
Ysolde: Let go? A vampire who walks right up to my door? No, no. Why did you come? # beat: question

* ["To take what my coven needs."]
    Ysolde: Needs! Those are somebody else's words in your mouth. We shall find out whose. # beat: proud
* ["I was told to. I don't know why."]
    Ysolde: Told to? By whom, I wonder? Interesting. Very, very interesting. # beat: doubt

- Ysolde: Hush now. Up to my tower with you. I have such a lot of experiments to try. # beat: taken
-> END
