# universal — ESP + Aimbot (one script)

Universal Roblox ESP and Aimbot in a single script, built on `gui-library` (iOS 26 liquid glass UI). No game-specific offsets — reads live Players, NPCs, Humanoids and the active Camera, so it works across most places.

## Load

```lua
loadstring(game:HttpGet("https://raw.githubusercontent.com/kirty65/universal/main/universal.lua"))()
```

Fetches `gui-library` read-only from its own repo (never modified):

```lua
https://raw.githubusercontent.com/kirty65/gui-library/main/gui_library.lua
```

## What's inside

One window with two tabs (plus the library's built-in Settings tab): **ESP** and **Aimbot**.

### ESP tab

| Control | Default | Notes |
|---|---|---|
| Enable ESP | off | keypicker `ESP_Key`, default `RightControl` |
| Team check | on | full team signature (Team object, attributes, Value objects, TeamColor) |
| Box | on | body parts only — tools, accessories and effect parts excluded |
| Health bar | on | |
| Name | on | `[prop]` / `[npc]` / `[npc prop]` suffix |
| Distance | on | studs |
| Tracer | off | |
| Auto reset | on | 1 s refresh + CharacterAdded/Removing + fallback ScreenGui rebuild |
| Health colouring / Team colouring | off | |
| Max distance | 1000 | 50–5000 studs |
| Update rate | 60 FPS | 30 / 60 / 120 |
| Reset ESP | — | manual rebuild |

Always on, no toggles:

- **Prop / hide-and-seek detection** — name, attributes, tags, child Value objects, bounded depth-3 scan. Morphed players get an amber box around the whole prop model.
- **NPC tracking** — live Humanoid NPCs (violet) and tagged/attributed prop-form NPCs (pink). Bounded BFS, nearest 36.

### Aimbot tab

| Control | Default | Notes |
|---|---|---|
| Enable aimbot | off | keypicker `Aim_Key`, default `MB2` |
| Activation | Hold key | Hold key / Toggle key / Always |
| Team check | on | same signature as ESP |
| Target NPCs | on | nearest 24 Humanoid NPCs |
| Wall check | off | raycast from camera to target part, characters/NPCs excluded |
| Show FOV circle | on | Drawing circle, ScreenGui fallback |
| Target mode | FOV | FOV / Distance |
| Target part | Head | Head / Body / HumanoidRootPart |
| FOV radius | 160 px | 10–800 |
| Max distance | 500 studs | 10–3000 |
| Aim method | Camera CFrame | Camera CFrame / Mouse move |
| Smoothness | 8 | 1–100 |

## Notes

- **Camera CFrame** runs on `BindToRenderStep` after the game camera. Games that override the camera in their own `RenderStepped` may fight it — switch Aim method to **Mouse move** for those.
- **Mouse move** needs `mousemoverel` in the executor; the script notifies once if it is missing.
- Custom team storage: extend `TEAM_ATTRS` / `TEAM_VALUE_NAMES` in `universal.lua`.
- Unload removes every connection, renderer, FOV visual and teardown is ordered.
- `RightShift` hides the menu (library default).

## Files

- `universal.lua` — the whole script.
- `README.md` — this file.
