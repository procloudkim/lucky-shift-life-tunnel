# LUCKY SHIFT: LIFE TUNNEL

A first-person auto-runner for [GitHub Game Off 2026](https://itch.io/jam/game-off-2026), made by procloudkim. Balance on a narrowing bridge, break through the enemies, and Shift back from the edge. A clear takes about three minutes.

SHIFT is a clutch recovery and a change of identity. A random reincarnation can unlock a new character for the Hall of Fame. Deploy a character you already own to earn EXP and strengthen the passive bonuses shared by future runs.

## Controls

| Input | Action |
| --- | --- |
| A/D or left/right arrows | Balance and move sideways |
| Mouse, left click | Aim and attack |
| Right click | Weapon special |
| Shift | Clutch rescue near the edge |
| Alt | Flip and aim in the air |
| R | Deploy from the lobby or return to the lobby |
| Esc | Release the mouse |

## Run from source

Open the project in **Godot 4.7 Standard** and run the main scene. The public source includes procedural fallbacks for the separately licensed models. The packaged game includes the credited production art.

To check the source build after importing the project:

    godot --headless --path . --fixed-fps 60 --script res://harness/smoke.gd -- --no-desktop-input

The Windows and single-threaded Web export presets are included. To reproduce the Web template on Windows, run:

    powershell -File harness/build_web_template.ps1 -Jobs 8

The script builds the pinned Godot template with the included Web audio and shutdown patches. The game uses a lightweight render mode on recognized software renderers. To request it manually, pass the user argument **--low-render** on Windows or add **?low=1** to the Web game URL.

## Rights and credits

Original game code and content are All Rights Reserved under [LICENSE](LICENSE). Third-party assets retain their respective terms. See [the asset manifest](assets/MANIFEST.json) and [the Noto Sans KR font license](assets/fonts/OFL.txt). The distributed game includes NOTICES.txt.

Codex assisted with implementation, tests, documentation, and scripts that generate some of the 3D geometry. The music and sound effects are procedurally synthesized in GDScript. The other credited assets come from their respective authors.
