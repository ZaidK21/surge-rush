# Surge Rush — Style Guide (v1)

Built from your reference pack, the first-person cockpit recording and the third-person driving recording.
Every Blender model, road piece, UI screen and lighting setup is checked against this page.

## 1. Art direction (current): "Chunky stylized"

Chosen after the realistic sedan attempts (archived in `blender/scripts/archive/`).

- **Proportions:** toy-like. Big wheels, short overhangs, a wide stance, and a tall rounded cabin that sits clearly on the body.
- **Shapes:** every part is one clean, generously rounded block. Parts never melt into each other: the cabin sinks into the body, and windows, lights and bumpers are separate pieces.
- **Color:** flat and bold. Dark trim for bumpers, grille and bezels. No fussy panel lines.
- **Brand signature:** a roof sign with an amber light strip.
- **Interior (seen in first person):**
  - An inner cabin shell gives real pillars and roof from inside, because Roblox draws only the outside of each surface.
  - The screen and phone sit below the driver's sightline.
  - The interior is two-tone, dark with tan accents.
- **This applies to everything:** buildings, props and traffic use the same rules.

### Original target (superseded)
 was "stylized-real", about 70% real / 30% cartoon

| | Real side (keep) | Cartoon side (push) |
|---|---|---|
| Proportions | Real car and building proportions; a sedan reads as a sedan | Wheels 5–8% larger, cabins slightly smaller, so silhouettes look chunkier |
| Edges | Crisp panel shapes | Bevels about 2× real size, so edges catch light and read at speed |
| Surfaces | Glossy car paint, glass, metal and rubber look different from each other | No photo textures: flat colors plus soft baked shading (ambient occlusion) and simple wear gradients |
| Detail | Anything you notice at 100+ studs/s: light shapes, grilles, mirrors, gantry signs | Skip what you can't see in motion: bolts, tiny vents, fine text |
| Light | Real sun direction and hard shadows | Shadows lifted (never pure black), slightly richer saturation, gentle bloom |

**Not this:** blocky Roblox-part cars or toy-like chibi proportions (too cartoony), or photo-scanned textures and a dull grey realism (too real).

## 2. Palette

Measured from the driving recording, then adjusted for the stylized look: saturation +18%, brightness +4%, shadows lifted.

**World neutrals (about 80% of the screen)**

| Use | Color |
|---|---|
| Asphalt, dark | `#23272E` |
| Asphalt, worn | `#3B3C49` |
| Concrete walls and barriers | `#A89F9D` |
| Light concrete, building facades | `#BCBCC2` |
| Glass and steel mid-tone | `#5B5E6B` |
| Lane-paint white | `#F2F3F7` |
| Sky near horizon | `#D0E4F3` |
| Sky highlight | `#F3FBFF` |

**Accents (about 20%; these give the city life)**

| Use | Color |
|---|---|
| Overhead and street sign green | `#1F8A5B` |
| Autumn foliage | `#E3A93A` |
| Summer foliage | `#5E9A4A` |
| Curb and chevron red | `#D8443A` |
| Lane yellow | `#F2C230` |
| Neon Market signage | `#FF4D8D` and `#3AD1E8` (night only) |

**Brand and UI:** graphite `#1E2124`, off-white `#F2EFEA`, concrete `#8A8F94`, and signal amber `#F2A33A` for the GPS route, money and surge pricing. The full UI set is in section 5b.

Rule: keep the world neutral so the cars, the amber GPS route and the passengers stand out. Swatch image: `docs/palette.png`.

## 3. Scale (Roblox studs)

An R15 avatar is about 5.5 studs tall, so 1 stud ≈ 0.33 m.

| Object | Size |
|---|---|
| Sedan | about 14.5 L × 5.5 W × 4.3 H studs (an R15 avatar must fit in the driver's seat) |
| Lane width | **14 studs** (real width would be about 10; it's 40% wider so high-speed driving stays forgiving) |
| City avenue | 4–6 lanes plus a median hedge |
| Expressway | 3 lanes each way plus shoulders |
| Building floor height | 12 studs |
| Street-light spacing | 60 studs (a steady rhythm of passing objects makes speed feel fast) |

## 4. Cameras (from your recordings)

**Third-person chase camera**
- The car fills about 30–35% of the screen width and sits in the lower third. The horizon is about 40% down from the top.
- The camera sits low, just above roof height, and trails slightly in turns.
- Field of view goes from 70° at a standstill to 85° at top speed. Light motion blur and road-edge streaking start above 70% speed.

**First-person cockpit camera**
- Positioned at the driver's eye. The player's avatar arms hold the steering wheel, which turns with steering input.
- The dark dashboard and the A-pillars frame the road, and the rear-view mirror is visible.
- The dashboard screen shows GPS directions.

## 5. HUD (minimal, Forza-like; v3 previews in `docs/ui/preview_v3_minimal/`)
- **Bottom-right (PC) / bottom centre (phone):** speedometer = big italic number + unit + thin arc that turns red
  near the top + small gear. No ticks. km/h by default, mph in Settings.
- **Bottom-left (PC) / top-left (phone):** round heading-up minimap (N marker, buildings, parks, water, amber route,
  soft surge glow), zooms with speed. Nothing under it on PC. Turn card (arrow + distance only) above it on PC,
  right of it on phone.
- **On the road:** amber chevrons along the route, a kerb ring at the destination, a small pin only in the last 60 m.
- **Top right:** the phone: job offer card, then a small pickup pill (icon · distance · time).
- **Top centre:** surge banner for 3 s, then a small pill; toasts below it. District name pops for 2 s.
- Words: only what a player needs. Helper texts show once. Main buttons CAPS italic, everything else sentence case.
- Amber only for the main action and the GPS route; the glow pulse only on the single most important button.

### 5b. Menus, popups and HUD share one look
- Source of truth: `src/StarterPlayerScripts/UI/Theme.lua` (tokens) and `UI/Kit.lua` (parts). Spec:
  `docs/ui/dealership_v2.html`. Never hard-code a colour or font in a screen.
- Surfaces: Ink `#0E1013` < Graphite `#1E2124` < Card `#202428` < Card2 `#262A2F`. Text: OffWhite `#F2EFEA`,
  Sub `#B4B8BD`, Mute `#8E9398`. Lines: OffWhite at 0.9 / 0.82 transparency.
- One accent, Amber `#F2A33A`: only the main action (buy / claim / accept) and the GPS route, never decoration. Mint `#8FD9BE` = gains, Red `#E0685F` =
  losses and errors, Premium `#8A5CFF` = Robux and the premium track only.
- Fonts: Gotham Heavy Italic for big headings, car names and main buttons; BuilderSans for everything else.
  No letter-spaced capital labels, except where several sections share one page (then normal spacing).
- Keys are shown as keycaps (`Kit.keycap`) that follow the device; a disabled button says why ("Reach rank 4").

## 6. City kit (seen in your references)
- **Roads:**
  - multi-lane avenues with diagonal hatch zones and zebra crossings
  - elevated expressway with concrete sound walls and on/off ramps
  - red/white chevron curbs on tight bends
  - overpasses and underpasses
  - roundabouts
- **Signage:** green overhead gantry signs, original traffic signs, billboards
- **Buildings:** grid-window concrete offices, glass towers, brick rowhouses, shophouses, the mall, the bank, the police station
- **Greenery:**
  - street trees in summer green and autumn yellow
  - median hedges
  - palms on the Coast
  - cherry trees in the Garden District

## 7. Lighting and weather
Presets are in `src/ReplicatedStorage/Config/LightingConfig.lua`: Day, Golden Hour, Evening, Night and Rain. The values are starting points to tune together in Studio from your screenshots.

## 8. Quality gates (every asset)
1. Silhouette check: recognizable as a black shape from 3 angles
2. Palette check: only colors from section 2
3. Triangle budgets:

   | Asset | Max triangles |
   |---|---|
   | Player car (all parts) | 22k, no single part over 6k (Roblox caps one mesh at 20k) |
   | Traffic car | 4k |
   | Building module | 2k |
   | Prop | 500 |

4. Textures ≤ 1024²; building facades share a texture sheet
5. A 4-angle preview render, approved by you before export
6. An in-game Studio screenshot in day and night lighting
7. Cars: the interior audit (`INTERIOR_AUDIT` in the convert log) is under its limits, and the 12-view review sheet (outside, cockpit, every seat, sideways glances, roof corners) has been looked at. See `blender/PIPELINE_LESSONS.md`
