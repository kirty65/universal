# universal — ESP + Aimbot + Magic Bullet (one script)

Universal Roblox all-in-one: ESP, Aimbot and Magic Bullet (silent aim + remote rewrite + bullet track) in a single script, built on `gui-library` (iOS 26 liquid glass UI). No game-specific offsets.

## Load

```lua
loadstring(game:HttpGet("https://raw.githubusercontent.com/kirty65/universal/main/universal.lua"))()
```

Fetches `gui-library` read-only from its own repo (never modified):

```lua
https://raw.githubusercontent.com/kirty65/gui-library/main/gui_library.lua
```

## Tabs

One window, three tabs plus the library's built-in Settings tab: **ESP**, **Aimbot**, **Magic Bullet**.

### ESP tab

| Control | Default | Notes |
|---|---|---|
| Enable ESP + key | off | keypicker `ESP_Key`, default `RightControl` |
| Team check | on | full team signature (Team object, attributes, Value objects, TeamColor) |
| Box / Health bar / Name / Distance | on | body parts only — tools, accessories, effect parts excluded |
| Tracer | off | |
| Auto reset | on | 1 s refresh + CharacterAdded/Removing + fallback ScreenGui rebuild |
| Health colouring / Team colouring | off | |
| Max distance | 1000 | 50–5000 studs |
| Update rate | 60 FPS | 30 / 60 / 120 |
| Reset ESP | — | manual rebuild |

Always on, no toggles: **prop / hide-and-seek detection** (amber box, name/attribute/tag/child-value matching, depth-3 scan) and **NPC tracking** (violet live Humanoid NPCs, pink prop-form NPCs, nearest 36).

### Aimbot tab

| Control | Default | Notes |
|---|---|---|
| Enable aimbot + key | off | keypicker `Aim_Key`, default `MB2` |
| Activation | Hold key | Hold key / Toggle key / Always |
| Team check / Target NPCs | on | nearest 24 Humanoid NPCs |
| Wall check | off | raycast, characters/NPCs excluded |
| Show FOV circle | on | |
| Target mode | FOV | FOV / Distance |
| Target part | Head | Head / Body / HumanoidRootPart |
| FOV radius | 160 px | 10–800 |
| Max distance | 500 studs | 10–3000 |
| Aim method | Camera CFrame | Camera CFrame / Mouse move |
| Smoothness | 8 | 1–100 |

### Magic Bullet tab

| Control | Default | Notes |
|---|---|---|
| Enable magic bullet + key | off | keypicker `MB_Key`, default `MB2` |
| Activation | Hold key | Hold key / Toggle key / Always |
| Hit chance | 100 % | rolled once per frame; all layers agree |
| Team check / Target NPCs | on | |
| Show FOV circle | on | separate circle from the aimbot's |
| Silent aim (mouse / ray hooks) | on | `mouse.Hit` / `Target` / `TargetSurface` / `UnitRay`, `ViewportPointToRay` / `ScreenPointToRay`, `Workspace:Raycast` / `FindPartOnRay*` from camera origin |
| Magic bullet (remote rewrite) | on | `FireServer` / `InvokeServer` target args rewritten |
| Remote scope | Smart | Smart / Weapon names / All remotes |
| Retarget character instances | on | character / Humanoid / body-part args swapped to the target |
| Bullet track (steer projectiles) | on | unanchored steered by velocity, anchored movers by CFrame |
| Track radius | 400 studs | 50–2000 |
| Target mode / Target part | FOV / Head | same options as aimbot |
| FOV radius / Max distance | 160 px / 500 | |
| Lead prediction + Lead amount | on / 100 % | per-target smoothed root velocity |
| Projectile speed | 600 studs/s | lead time and steer speed |

**How Magic Bullet lands:**
- **Silent aim** — while active, `mouse.Hit` returns the target position, `mouse.Target` the target part, `mouse.UnitRay` a ray from the camera. Camera rays (`ViewportPointToRay`, `ScreenPointToRay`) are redirected at the target. `Workspace:Raycast`, `Spherecast`, `Blockcast` and `FindPartOnRay*` are redirected when the ray origin is within 6 studs of the camera or within 10 studs of your own character (head/muzzle casts).
- **Remote rewrite** — outgoing `FireServer` / `InvokeServer` args are rewritten recursively (depth 4, into tables too): position `Vector3` (>3 magnitude, farther than 15 studs from camera and 10 studs from your character) → target position; small `Vector3` (≤3) → direction to target, length preserved; `CFrame` → target position with rotation; `Vector2` in viewport → target screen point; `Ray` from camera/character → ray toward target; target character `Instance` → target part/model.
  - **Smart** (default) — rewrites every remote except names carrying blocked movement/UI/economy keywords (teleport, move, jump, dash, position, cframe, cam, chat, buy, shop, team, inventory, render, place, door, key, etc.). Pure string/number remotes pass through untouched.
  - **Weapon names** — only remotes with a weapon keyword in the name (fire, shoot, bullet, projectile, attack, hit, damage, ray, gun, weapon, melee, etc.) or a weapon string in the first three args.
  - **All remotes** — every Fire/Invoke while active.
- **Bullet track** — runs on `BindToRenderStep` at Last priority (after game scripts each frame). New BaseParts (max dimension 30 studs) via `Workspace.DescendantAdded`; unanchored steered with `AssemblyLinearVelocity` plus a CFrame nudge (beats `LinearVelocity`/`AlignPosition` constraints), anchored watched for movement then moved by CFrame. Max 128 tracked, 4 s lifetime, radius-bounded.
- A one-time `Magic Bullet` notification on load prints hook status: `hooks: namecall on | index on | mouse on` — tells you immediately if the executor refused a hook.

## Bench notes

- Aimbot and Magic Bullet both default to `MB2`. If both are enabled, holding MB2 runs both (camera aim + rewritten shots). Change `Aim_Key` or `MB_Key` in the keypicker to separate them.
- Client-side only. Games that validate hits **server-side** (server raycast, distance checks, rate limits) cannot be beaten from the client — remote rewrite lands where the game trusts client targets; bullet track lands on client-physics projectiles.
- `hookmetamethod`, `getnamecallmethod`, `newcclosure`, `getrawmetatable`, `setreadonly` are guarded; a missing one disables that layer only.
- Camera CFrame mode can fight games that override the camera in their own `RenderStepped` — switch Aim method to Mouse move for those.
- `Library:OnUnload` disconnects everything, removes all FOV visuals and clears caches/tracked bullets.

## Files

- `universal.lua` — the whole script.
- `README.md` — this file.
