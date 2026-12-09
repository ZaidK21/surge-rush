# Hand-over: Surge Rush (read this first)

This project was built in a Claude Code cloud session and moved to a local session in Dec 2026.
Read this file, then `README.md`, `docs/DESIGN_PROGRESSION.md` and `blender/PIPELINE_LESSONS.md`.

## The game

Surge Rush is a Roblox ride-hailing arcade game: drive passengers across a city, earn cash and EXP, climb 10 ranks,
buy cars from a dealership. Luau code is synced into Studio with Rojo (`default.project.json`).

## Rules the owner set (keep them)

- Fixes are generic: fix the system or the pipeline, never one car or one case.
- Very high quality and no "AI slop": no generic templated UI, no filler text.
- No NonCommercial-licensed models (the game earns Robux). Real cars are debadged and renamed.
- Credit every CC-BY model (list: `docs/CAR_CANDIDATES.md`, "Credits we must show").
- Keep the owner's personal details out of files, commits and requests to outside services.
- No AI model names or IDs in commits or files.
- Don't start large new work (conversions, laptop setup) before the owner asks.
- Decided: 1-3 passengers; I (Claude) pick paint colours; a game logo replaces badges; traffic cars have no
  interiors; police cars are AI only; buildings are not enterable; Claude designs the map.

## Folders

| Folder | What |
|---|---|
| `src/` | Luau code (Rojo). `ReplicatedStorage/Config` holds every number; `Shared` holds pure logic |
| `docs/` | design (`DESIGN_PROGRESSION.md`), car sources and licences (`CAR_CANDIDATES.md`), UI mockups (`docs/ui/`) |
| `tools/` | static checks: `check_config.py` (config cross-check), `pacing.py` (progression model) |
| `blender/scripts/` | the car conversion pipeline (`convert_car.py` + helpers); cars are listed in `cars.json` |
| `blender/exports/cars/` | converted cars: `<Stem>.fbx` for Roblox, `.blend` and `_preview.blend` for review |
| `assets_src/` | downloaded source packs (luxury, vintage, police, traffic, city, economy) |

## Setup on this computer

Studio and Rojo: see `PHASE1_SETUP.md`. In Studio, `Tests/RunAll` must print `[Tests] N passed, 0 failed`.
Studio test keys (Studio only): 1 fake trip, 2 +$50k, 3 fill rank bar, 4 pass trial, 5 police escape.

Car pipeline (Windows), once:
1. Install Python 3.13 from python.org (tick "Add python.exe to PATH").
2. From the project folder run `blender\setup_windows.bat` (makes `venv\`, installs bpy 5.3, numpy, scipy,
   scikit-image, pillow). No Blender app needed: the pipeline uses Blender's Python module.

Per car: `blender\run_car.bat <cars.json key>` converts it and writes `blender/exports/review/<Stem>_review.png`
(12 views), `<Stem>_qa.png` (outside hole check, magenta = hole) and `<Stem>_convert.log`.
`--render-only` re-renders without converting. A conversion takes a few minutes.

## Status (Dec 2026)

Done and tested in Studio (59 tests pass): Phase 1 driving, ranks/EXP/trials, dealership + garage + tuning +
mastery, quests, login streak, events, Driver Pass, monetization, live ops (surge, rush hour), leaderboards,
menu pages (simple style), Studio test keys.

Done in code, not yet verified in Studio:
- GPS re-routes when the driver leaves the route or drives the wrong way (`GPSController`, `RoadGraph.FindBestPath`).
- Starter car config points at the converted `StarterSedan` model.
- Phase 2, the trip loop (see README "Phase 2 files" and the Studio checklist there): orders on the phone,
  pickup with 1-3 riders, drop-off, fare / tip / stars, `GameEvents.TripCompleted`. Tests: `Tests/TripSpec`.
- Tuning now changes the car: VehicleService applies `Economy.TunedStats` (Engine, Armor) when it spawns a car.
  Before this, bought tuning levels had no effect on driving.
- Getaway (criminal) orders are OFF (`GameConfig.Criminal.OffersEnabled = false`) until PoliceService exists.
  Studio key 6 forces one for testing. A getaway pays but never rates: it leaves the rating, the 5-star streak and
  5-star quests alone (`summary.Rated = false`).

- Menu and HUD v2 (README "Menu and HUD v2"): all six menu pages rebuilt to the approved Dealership spec, with live
  3D cars (ShowroomService + CarStage), a confirm card for purchases, keyboard / gamepad / touch hints. The HUD,
  phone, toasts, surge banner and streak popup use the same Theme and Kit. Cosmetics now show on the car you drive
  (CarLook in VehicleService). Same remotes; no server rule changed. Leaderboard rows now also carry the UserId
  so your own row is highlighted.

- Menu, HUD and GPS v3 minimal (README "Menu, HUD and GPS v3"): every menu page, the HUD and the phone follow
  the approved previews in `docs/ui/preview_v3_minimal/`. New: Settings panel (saved, sanitized by the server),
  UI sounds, phone drive pad, mph option, GPS chevrons / kerb ring / pin / turn card / chime, and a mixed test
  city (3 one-way roundabouts, coast road and sea, outskirts road, parks). Tests: `Tests/SettingsSpec`.

- Weather and guided first trip (README "Weather and the guided first trip"): rain is now an overlay on any
  time of day (before, it jumped the clock to 14:00 and never fell at night), with client rain, wet roads and
  clouds; a new player's first order is the guided first trip with 4 one-line tips. Tests pass on a real Roblox
  server (Open Cloud Luau execution, see below) and the server boots clean; the client parts (drops, tips) still
  need a look in Studio.

- AI traffic and police (README "AI traffic and police"): client-side traffic on the road graph (keeps right,
  counter-clockwise roundabouts, fewer cars on phones) and server police for getaway jobs (heat 1-3, roadblocks,
  escape by line of sight, bust = no fare only). Getaway orders are on. Placeholder bodies. Tests pass on Roblox
  servers, and a scripted chase there approached, raised heat, placed a roadblock, busted and escaped as designed.
  Later: junction right of way for traffic and police sirens (original sound, asset 116534314214986).

Cars converted: X7 and E-Class (luxury, the two reference cars) and the starter (Nissan Versa hatchback by
Velrifea, CC-BY, `cars.json` key `eco_starter_versa`, stem `StarterSedan`, shown in game as "Pacer Sedan").
Economy first pass (Dec 9, not done): Lumo Hatch (`eco_felicia`) leaks 1.50 QA 0, Mareva Saloon (`eco_logan`) leaks
1.16 QA 74, Sprite Type S (`eco_civic_tr`) leaks 0.08 crumbs 0.19 QA 81, Kaze Sedan (`eco_civic22`) leaks 0.59 QA 76.
Outsides are close; brand marks left: the Sprite's embossed "H" logos and "Type R" script (debadge turns them into
paint, but raised paint letters still read), the Renault diamond and the Skoda arrow modelled into the grilles.
Every interior shows the cabin liner's blobby pillars (also the starter's): the voxel liner is the wrong method for
visible trim. Proposed next: real pillar and roof-rail trim pieces built from the window outlines, liner only for
what they don't cover.

### The starter car: status (Dec 9)

Interior audit passes: `INTERIOR_AUDIT leaks=0.91 crumbs=0.01` (limit 1.0 / 0.5; was 1.92 / 0.05). Three generic
fixes did it (lessons 32-33): the liner's rear cut follows the body (the hatch's boot floor was cut off), a last
debris pass removes generated fragments an occupant sees, and faces reaching into a wheel house are split before
they are squashed out of it. Outside hole check `QA_TOTAL 276` (was 440): a little magenta in one rear spoke gap
and at the ends of the front grille. The rear wheels' lower spokes show the ground behind (no wheel house below
the axle), like a real car.

Reference cars after the same change (leaks / crumbs / QA px): E-Class 0.28 / 0.01 / 1052 (was 0.28 / 0.13 / 1206),
X7 0.41 / 0.12 / 47 (unchanged). After the Dec 9 economy fixes (commit 92b9b77): starter 0.89 / 0.01 / 276,
E-Class 0.28 / 0.01 / 1052, X7 0.38 / 0.12 / 47. The cull is not fully deterministic: the same code can differ by
a few culled faces (0.01 crumbs) between runs, so re-run before blaming a change for a difference that small. Rule: every pipeline change re-runs all three cars (`lux_bmw_x7`, `lux_mb_w212`,
`eco_starter_versa`) and no audit number may get worse. Test a change on copies (a temporary `cars.json` key with
another stem) so the real exports stay intact. The X7 is an internal test car only (BeamNG origin): never publish it.

Cloud test place (private experience "Surge Rush TEST"): universe `10781076194`, start place `133556933927377`.
The Open Cloud key is a network secret on the owner's Default cloud environment (header `x-api-key`, host
`apis.roblox.com`), never in files. Cloud sessions get `rojo`, `luau` and `luau-lsp` from the environment's
setup script. Build: `rojo build -o SurgeRush.rbxl`. Type check:
`rojo sourcemap -o sourcemap.json && luau-lsp analyze --definitions=@roblox=/usr/local/share/roblox/globalTypes.d.luau --sourcemap=sourcemap.json src`
(about 160 known type-annotation warnings, none a runtime bug as of Dec 9). Built places use placeholder car
bodies: the real cars live in Studio under ServerStorage/Vehicles.
Run the tests on Roblox's servers without Studio: publish, then POST
`{"script": "require(game.ServerScriptService.Tests.RunAll)()", ...}` to
`/cloud/v2/universes/<u>/places/<p>/versions/<v>/luau-execution-session-tasks` and poll the returned path
(Main does not run there: start services yourself). Client scripts cannot run there.

## Next steps, in order

1. Replace the liner's visible pillars with real trim pieces (see above), finish debadging, then convert the
   remaining cars class by class (all downloaded, see `docs/CAR_CANDIDATES.md`; Economy first).
2. Verify v3 in Studio (README "Studio checklist (v3)", then "Studio checklist (menu)"), on PC, a gamepad and
   the phone emulator. Later: rim style meshes (only the rim colour shows now), a roundabout exit card.
3. Verify Phase 2 in Studio (README checklist). Then the optional passenger behaviour modules in
   `ServerScriptService/PassengerBehaviors/` (hooks `OnPickup`, `OnTick`, `OnDropoff`; TripService runs without them).
4. The map and buildings (City Pack: per-model licences on poly.pizza still unchecked; the site blocks automated
   requests, so the owner sends the pack or its licence list), and real traffic and police bodies in place of
   `Shared/BoxCar` (models downloaded: Phoenix 455 Interceptor, Fairheaven LT '80, generic passenger car pack).
5. Before launch: Creator Dashboard IDs in `MonetizationConfig`/`LiveOpsConfig`, licensed or original radio music,
   one `DistrictAnchor` part per district, the credits screen, the game logo.
