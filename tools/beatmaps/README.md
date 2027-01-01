# Beat map tools

Two pages for designing The Raid's music combat:

- **Beat map maker** (`mapper.html`): one track per instrument, fill from the audio, tap, edit, solo, snap, and
  save a folder per song (one file per track plus `tracks.json`).
- **Fight demo** (`fight.html`): open a saved song folder, choose which track each skill follows, pick a
  difficulty (the grid the notes land on) and fight.

## Build

You need ffmpeg, Python with numpy, the combat songs in `game/assets/music/`, and each song split into six parts:

```powershell
pip install numpy demucs
python -m demucs -n htdemucs_6s -o "$HOME\Documents\TheRaid-stems\stems" game\assets\music\boss.wav
python tools\beatmaps\build.py --songs boss
```

Without `--songs` it builds `boss`, `battle` and `boss_final`. The pages go to `Documents\TheRaid-stems\pages`
(`--out` changes that); open them in Edge or Chrome. Beat times come from the game's `beatmaps.lua`.

The built pages and the split parts contain the music, which must never be committed.
