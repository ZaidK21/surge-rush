# Phase 1 — Setup and test guide

Phase 1 = driving physics, third-person and first-person cameras, GPS (minimap + dashboard screen),
speedometer, a block-out test city, day/night lighting, and the starter car (Pacer Sedan) from Blender.

> None of this code has been run in Roblox Studio yet (there is no Studio in the build environment).
> Expect a round of small fixes after your first Play. Paste me the Output window text and I'll fix it.

## 1. Get the code into Studio (Rojo)

1. Install **Rojo**: either the VS Code extension "Rojo", or the command-line tool from rojo.space.
2. Install the **Rojo plugin** in Roblox Studio (Plugins tab → Manage Plugins, or from rojo.space).
3. Unzip the project. In the `RideHailingGame` folder, start the sync server:
   - VS Code: open the folder → Command Palette → "Rojo: Start server"
   - or in a terminal inside the folder:
     ```bash
     rojo serve
     ```
4. Open a new **Baseplate** place in Studio. **Delete the Baseplate part and the SpawnLocation** (the game builds its own map).
5. Plugins tab → Rojo → **Connect**. Scripts appear in ReplicatedStorage, ServerScriptService and StarterPlayerScripts.
6. Home → Game Settings → **Avatar → Avatar type: R15** (needed for hands on the steering wheel).
7. Press **Play**. The Output window should show:
   - `[Surge Rush] server ready`
   - `[Surge Rush] client ready`

   The first start takes a few seconds while the terrain is built.

## 2. Controls

| Key | Action |
|---|---|
| Walk to the amber pad at the Hub, press **E** | Get your car |
| **C** | Call your car to the nearest road |
| **W / S** or arrows | Throttle / brake / reverse |
| **A / D** | Steer |
| **Space** | Handbrake (drift) |
| **V** | Switch third-person ⇄ first-person |
| Hold **right mouse** | Look around (third person) |
| **R** | Flip car upright |
| **F** | Exit car |
| **G** | GPS route to a random test destination |
| **L** (Studio only) | Cycle Day → Golden Hour → Evening → Night → Rain |

## 3. What to test (and tell me about)

- [ ] Car spawns, you sit in it, it drives. **Feel:** too slippery or too grippy? Too slow? Steering too twitchy?
- [ ] Drift with Space through a corner.
- [ ] Drive the elevated expressway loop east of the ring road at full speed.
- [ ] **V** toggles views. In first person: are your hands on the wheel, and does the wheel turn?
- [ ] Press **G**:
  - Does the amber route appear on the minimap?
  - Does the dashboard screen show the arrow and distance?
  - Does the beacon appear in the world?
  - Does it re-route when you take a wrong turn?
- [ ] Press **L** through every lighting preset. Check that street lights and window lights turn on at night.
- [ ] Frame rate while driving fast downtown.

**Tuning knobs, if you want to try yourself:**
- Driving feel: `src/ReplicatedStorage/Shared/ArcadeChassis.lua` → the `TUNE` table at the top
- Per-car speed and handling: `VehicleConfig.lua`
- Camera: `GameConfig.Camera`

## 4. Import the Blender car (Pacer Sedan)

Until you do this, the game uses a placeholder car built from parts, so you can test driving first.

1. Studio → Avatar tab → **Import 3D** → select `blender/exports/starter/PacerSedan.fbx` (converted from your model; the older procedural car is `blender/exports/PacerSedan.fbx`).
2. In the importer, keep the object names. Make sure the car is about **14.7 studs long** (including mirrors).
   If it imports 100× too big or too small, change the importer's unit/scale setting and re-import.
3. Insert it. You get a Model containing parts named `Shell`, `Glass`, `Trim`, `Interior`, `Wheel_FL` and so on.
4. Rename the Model to **`PacerSedan`**.
5. In ServerStorage, create a Folder named **`Vehicles`** and move the model into it.

The game now builds the starter car from your model automatically. Paint, glass tint and light colors are applied by code (`VehicleFactory.lua`), so new paint variants never need a re-import.

**If it's a Rojo place:** the Vehicles folder lives only in Studio. Save the place file (`.rbxl`) so the imported model is kept.

## 5. Known limits in Phase 1
- Other players see your wheels and steering wheel as still, and your arms in the normal seated pose. Syncing those comes later.
- The rain preset changes lighting only. Rain particles and wet roads come in a later visual pass.
- No saving yet. Cash, rank, owned cars and DataStore arrive in Phases 2–3.
- The city is a block-out made of Roblox parts. It gets replaced district by district with Blender models.
