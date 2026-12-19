# Surge Rush — Project Structure

Phase 0 (schemas) and Phase 1 (driving, cameras, GPS, test city, starter car) are written. Start with `PHASE1_SETUP.md`.

The career, dealership, Driver Pass, store and live-ops systems are also written, server and client (design: `docs/DESIGN_PROGRESSION.md`). Phase 2 (the trip loop) is written: TripService fires `GameEvents.TripCompleted`, which they all earn from.

## Explorer hierarchy

```
ReplicatedStorage
├── Config/                      (ModuleScripts — all balancing lives here)
│   ├── GameConfig               global knobs: distances, dispatch, trip, rating, bust rules
│   ├── RankConfig               ranks (the career): EXP, tiers, trials, payouts, class unlocks, rank-up cash
│   ├── VehicleConfig            5 classes (Economy, Comfort, Vintage, Luxury, Super) + every car and price
│   ├── TuningConfig             Engine / Armor / Comfort upgrades, per-car mastery rewards
│   ├── CosmeticsConfig          paints, finishes, rims, underglow, roof signs, horns, plates, titles
│   ├── DriverPassConfig         seasons, Pass XP, Free + Premium reward tracks
│   ├── LiveOpsConfig            surge events, rush hour, login streak, weekly leaderboards, 2-week events
│   ├── MonetizationConfig       game passes + developer products (ids from the Creator Dashboard)
│   ├── DistrictConfig           districts and the rank that sends orders there
│   ├── PassengerConfig          passenger types (add one entry = new special passenger)
│   ├── QuestConfig              daily + weekly quest pools
│   ├── PoliceConfig             heat levels 1-3: police cars, roadblocks, speed; sight and escape rules
│   └── TrafficConfig            AI traffic: count (fewer on phones), lanes, speeds
├── Shared/
│   ├── Remotes                  creates/returns every RemoteEvent/RemoteFunction
│   ├── Economy                  pure rules shared by client + server: prices, gates, EXP, streak, weeks
│   ├── Objectives               quest / trial / event progress from a trip or an escape
│   ├── Types                    shared Luau types
│   └── MathUtil                 studs↔km, ETA, curve interpolation
└── Assets/                      client-visible meshes: NPC props, UI icons

ServerStorage
├── Vehicles/                    car Models (Blender meshes + chassis rig)
├── Police/                      police car models
└── Passengers/                  NPC rigs

ServerScriptService
├── Main (Script)                boots services in order
├── Services/
│   ├── DataService              DataStore load/save, retries, session lock, autosave, BindToClose, migrations
│   ├── GameEvents               server event bus: TripCompleted, TripCancelled, CriminalEscaped, Busted
│   ├── ProgressService          EXP, ranks, tiers, trials, mastery, quests (listens to GameEvents)
│   ├── ShopService              dealership, tuning, cosmetics, plates, titles
│   ├── DriverPassService        Pass XP, tier claims, Premium
│   ├── LiveOpsService           surge, rush hour, streak, leaderboards, events
│   ├── MonetizationService      ProcessReceipt (idempotent), game passes, grants
│   ├── VehicleService           spawning, ownership, network owner, sanity checks
│   ├── TripService              orders, pickup → drop-off, stop-hold check, ETA, crashes, stars, payout
│   ├── Riders                   rider characters (spawn, board, sit, get out)
│   ├── PoliceService            getaway chases: heat, roadblocks, escape by line of sight, bust
│   └── AntiExploitService       speed/teleport checks, remote rate limits
└── PassengerBehaviors/          optional per-passenger hooks (UrgentTimer, Getaway…)

StarterPlayer/StarterPlayerScripts
└── Controllers/
    ├── CameraController         chase camera; FPV toggle (V / gamepad Y) off at launch
    ├── GPSController            route, chevrons, kerb ring + pin, turn chime; dashboard SurfaceGui (FPV)
    ├── HudController            minimap, speedometer, turn card, district name, controls hint
    ├── SettingsController       the player's settings (gear in the menu top bar)
    ├── VehicleInputController   throttle/steer input, client-side physics feel
    ├── ProfileController        read-only copy of your profile for the UI
    ├── LiveOpsController        toasts, surge banner, rush hour tag, daily streak popup
    ├── MenuController           the MENU (M / gamepad Select): Dealership, Garage, Driver Pass,
    │                            Quests, Leaderboards, Store  (pages in UI/Menu/)
    └── FeedbackController       camera shake, FOV kick, sounds, VFX

StarterGui                       (built in code; the phone card is UI/Phone, driven by TripController)

Workspace
├── Map/ (Roads, Buildings, Props)  Blender meshes
├── Zones/ (PickupPoints, DropoffPoints, Hub)
└── Terrain                      generated from heightmap
```

## Style

See `STYLE_GUIDE.md` (stylized-real 70/30, palette, scale, cameras, HUD, city kit, quality gates) and `docs/palette.png`.

## Blender pipeline

```
blender/
├── references/   your reference images go here
├── scripts/      bpy scripts that generate each asset (re-runnable, versioned)
└── exports/      .fbx files for the Roblox 3D Importer + preview renders
```

Before converting a model or writing a generator, read `blender/PIPELINE_LESSONS.md`. Python packages: `blender/scripts/requirements.txt`.

## Locked decisions (Dec 2026)

| Topic | Decision |
|---|---|
| Name | **Surge Rush** — simple, sleek wordmark |
| Brand colors | Neutral: graphite `#1E2124`, warm off-white `#F2EFEA`, concrete grey `#8A8F94`; one accent, signal amber `#F2A33A`, for "surge"/money/GPS route |
| Art style | **Chunky stylized** (toy proportions, clean rounded blocks, flat bold colors, amber roof sign). See STYLE_GUIDE.md section 1 |
| Time/weather | Day, evening, golden hour, night + rain |
| Platform | **PC first** (keyboard/mouse), still scaled to run on phones |
| First-person HUD | Forza style: round minimap bottom-left + speedometer bottom-right stay visible, dashboard screen also shows GPS. Third-person: same minimap |
| Driver | Player's own Roblox avatar; in first person a separate 3D cockpit per class with gloved hands on the wheel (next update) |
| Passengers | Standard Roblox avatars |
| Motorbikes | None — cars only |
| Ranks | 10: Novice → Initiate → Apprentice → Adept → Vanguard → Champion → Paragon → Grandmaster → Mythic → Ascendant |
| Starter car | "Pacer Sedan": "[FREE] Nissan Versa 1.8 SL 2010" by Velrifea (Sketchfab, CC-BY), a 5-door hatchback, debadged and converted like the other cars (`cars.json` key `eco_starter_versa`). Its photo textures are not used. The old stylized Pacer is retired |
| Cars | Bought with cash at the dealership. Ranks open classes: Economy 1, Comfort 2, Vintage 4, Luxury 5, Super 8 |
| Robux | Cosmetics, Driver Pass, cash packs, passes. Never ranks, classes or stats. No loot boxes |
| Workflow | Rojo sync into Studio |

## City districts and unlocks (soft gate)

Every district can be driven from day one; dispatch only sends orders to districts your rank has unlocked (`DistrictConfig`).

| Rank | Unlocks |
|---|---|
| 1 Novice | Surge Hub, Downtown, Old Town, Expressway Ring |
| 2 Initiate | Neon Market |
| 3 Apprentice | Airport (Airport Rush orders) |
| 4 Adept | Garden District |
| 5 Vanguard | Coast |
| 6 Champion | Highlands |
| 7 Paragon | Harbor Docks (getaway hotspot) |
| 8 Grandmaster | Skyline Heights (VIP heavy) |
| 9 Mythic | Summit Pass |
| 10 Ascendant | Endless Ascendant Levels (prestige). Surge events run city-wide for everyone from rank 1 |

## Progression design (~60 h to Ascendant)

Full design and the reasons: `docs/DESIGN_PROGRESSION.md`. Model: `tools/pacing.py` (re-run after changing any number; `tools/check_config.py` fails if the Luau configs drift from it). Assumes ~30 trips/hour and quests done daily.

| Rank | Hours in rank | Total hours | EXP to fill | Tiers | Promotion trial | Min rating | Opens |
|---|---|---|---|---|---|---|---|
| Novice | 0.25 | 0.25 | 600 | 1 | — | — | Economy class |
| Initiate | 1 | 1.25 | 2,500 | 2 | Clockwork: 3 on-time trips in a row | — | Comfort class, $5k |
| Apprentice | 2 | 3.25 | 6,000 | 3 | Five Star Service: 3 five-stars in a row | — | $7.5k |
| Adept | 3.5 | 6.75 | 11,500 | 3 | Final Call: 2 Airport Rush on time | 4.0 | Vintage class, $10k |
| Vanguard | 5 | 11.75 | 18,500 | 4 | Clean Getaway: escape 1 Getaway Job | 4.0 | Luxury class, $15k |
| Champion | 7 | 18.75 | 28,000 | 4 | Red Carpet: 3 five-star VIP rides | 4.3 | $20k |
| Paragon | 9.5 | 28.25 | 42,000 | 5 | Untouched: 5 no-crash trips in a row | 4.3 | $25k |
| Grandmaster | 13 | 41.25 | 61,000 | 6 | Most Wanted: escape 2 Getaway Jobs | 4.5 | Super class, $40k |
| Mythic | 18 | 59.25 | 91,000 | 7 | The Ascension Run: 8 five-stars in a row | 4.5 | $50k |
| Ascendant | endless | — | 27,000 per Ascendant Level (~5 h) | — | — | — | $75k, gold sign |

Cars (24 cash cars + event cars): owning all of them takes about 135 h, whichever way you buy. The longest save is ~19 h (the last Super). The first Super comes at ~31 h if you chase it, or ~85 h if you buy everything cheaper first.

Systems that keep it fresh without pure grinding:
- **Tiers**: cash every tier, so the bar moves every 15 min early and every 2–3 h late.
- **Promotion Trials**: a short skill test at the end of each rank. Extra EXP is banked up to 25% of the next rank, so nothing is wasted while you attempt it.
- **Dealership**: every class has 5 cars; each class plays differently (Vintage +20% EXP, Luxury VIPs, Super +10% fares).
- **Car mastery**: 20 levels per car from driving it, a reward every 2 levels (cash, satin, custom plate, Pass XP, a tip perk, rims, sign, pearl, badge).
- **Car tuning** (`TuningConfig`): Engine / Armor / Comfort, 10 levels each, priced by class.
- **Driver Pass**: 6-week seasons, 50 tiers, free and Premium tracks.
- **Daily/weekly quests + login streak**: about half of all EXP; a missed day is forgiven.
- **Surge events** every 15–25 min in a random district (2x fares, 1.5x EXP), **Rush Hour** on weekend evenings (UTC).
- **Weekly leaderboards** (cash, 5-star streak, getaways, surge trips) with cash, a sign and a title for the top.
- **2-week events** with tokens and an event car that can be earned.

## Phase 1 files

| Where | File | Role |
|---|---|---|
| ReplicatedStorage/Shared | ArcadeChassis | client-side raycast car physics (arcade feel) |
| | RoadGraph | road network + A* routing (GPS, spawning, minimap) |
| | MathUtil, Signal, Remotes | helpers / networking |
| | Economy, Objectives | progression rules (pure, tested by Tests/EconomySpec in Studio) |
| ServerScriptService | Main | boots services |
| Services | MapBuilder | the city (roads, road graph, City Pack models; see "City map") |
| | VehicleFactory | builds a car (placeholder or imported Blender model) |
| | VehicleService | spawn, network ownership, speed/teleport checks |
| | LightingService | day / golden hour / evening / night / rain cycle |
| StarterPlayerScripts/Controllers | VehicleInputController | seat detection, input, physics stepping |
| | CameraController | chase camera; cockpit camera (V) off at launch (`GameConfig.Camera.FirstPerson`) |
| | CockpitController | first-person cockpit (ReplicatedStorage.Cockpits.<Class>, Config/CockpitData): wheel, gloves, sleeves, Vintage stick / Super paddle shifts, gauges (UI/CockpitGauges) in place of the HUD speedo; off until `FirstPerson` is on |
| | GPSController | routing, re-routing, turn instructions, beacon |
| | HudController / DashboardController | minimap + speedometer / in-car GPS screen |
| | DebugController | G test route, L lighting (Studio) |
| StarterPlayerScripts/UI | Theme, Minimap, Speedometer, DashboardScreen | UI components |
| blender/scripts | pacer_sedan.py | procedural starter car (re-runnable) |
| blender/exports | PacerSedan.fbx/.obj/.blend + renders | import into Studio |

## Career, shop and live-ops files

| Where | File | Role |
|---|---|---|
| ReplicatedStorage/Config | TuningConfig, CosmeticsConfig, DriverPassConfig, LiveOpsConfig, MonetizationConfig | all numbers for these systems |
| ReplicatedStorage/Shared | Economy, Objectives | pure rules used by both sides (the UI shows the same lock reasons the server enforces) |
| Services | DataService, GameEvents | profile (versioned schema + migrations), session lock, event bus |
| | ProgressService | EXP, tiers, trials, mastery, quests; listens to `GameEvents.TripCompleted` / `CriminalEscaped` |
| | ShopService, DriverPassService, LiveOpsService, MonetizationService | dealership + paint shop, pass, surge / streak / leaderboards / events, Robux |
| ServerScriptService/Tests | RunAll, EconomySpec | run automatically in Studio play; results in Output: `[Tests] N passed, 0 failed` |
| StarterPlayerScripts/Controllers | ProfileController, LiveOpsController, MenuController | profile mirror, toasts + surge banner + streak popup, the MENU |
| StarterPlayerScripts/UI | Theme, Kit, CarStage, Menu/Dealership, Garage, Pass, Quests, Leaderboards, Store | colours + fonts, shared UI parts, live 3D car previews, the six menu pages |
| tools | pacing.py, check_config.py | pacing model; config cross-checker (run both after any balance change) |

Before publishing: create the game passes and developer products on the Creator Dashboard and paste their ids into `MonetizationConfig` (and each event's `Car.ProductId` in `LiveOpsConfig`). Items with id 0 show "Coming soon". Place one part tagged `DistrictAnchor` with a `DistrictId` attribute in each district so the minimap can ring the surge district.

## Phase 2 files (the trip loop)

| Where | File | Role |
|---|---|---|
| ReplicatedStorage/Shared | TripMath | pure trip rules: ETA, stars, fare, tip, EXP, party size, passenger pick, bust penalty |
| | Districts | which district a point is in (from the `DistrictAnchor` parts) |
| Services | TripService | orders, pickup, ride, drop-off, payout, crash check, cancel; fires `TripCompleted` / `TripCancelled` |
| | Riders | the rider characters: wait at the kerb, walk to the car, sit (welded, massless), get out, walk away |
| | MapBuilder | now also places the greybox `DistrictAnchor` parts |
| StarterPlayerScripts/Controllers | TripController | phone, E/Q (D-pad right/left) accept/decline, GPS owner "trip" |
| StarterPlayerScripts/UI | Phone | the phone card: order, trip in progress, summary |
| ServerScriptService/Tests | TripSpec | tests for TripMath, Districts, tuned stats |

Rules (numbers in `GameConfig.Dispatch`, `Trip`, `Rating`): orders arrive only while you sit in your car's driver
seat. Fare, km and ETA come from the planned road route, so driving in circles earns nothing. The ride clock runs
from boarding until you slow down (8 studs/s or less) in the drop-off ring. A crash means losing at least 45 studs/s within 0.3 s with
something solid ahead (braking, drifting and landings never count). Cancelling before pickup is free; after
pickup the rider rates 1 star.

### Studio checklist

1. Play. Output shows `[Tests] N passed, 0 failed` and no red errors.
2. Sit in the car. Within about 6-18 s an order appears on the right: **E** accepts, **Q** declines (D-pad on a
   gamepad, tap on touch). Decline, and a new order comes about 3 s later.
3. Accept: the GPS routes to the pickup and the riders stand on the pavement. Stop in the ring: they walk over
   and get in (1-3, back seats first).
4. Drive to the drop-off and slow down in the ring. The phone shows stars, fare, tip and EXP; the menu shows the
   cash and EXP added.
5. Bump a wall hard during a ride: the phone edge flashes red and counts a bump. Braking hard must NOT count.
6. Press C mid-ride (respawn the car): the riders move to the new car.
7. Cancel during a ride (press twice): the riders get out beside the car and the rating takes 1 star.
8. Key 6 (Studio): the next order is a getaway job (2 riders, police alert, no rating).
9. G (test route) does not replace an active trip route.

## Menu and HUD v2 (one look everywhere)

Spec: `docs/ui/dealership_v2.html`, `docs/ui/mockup_dealership_v2.png`, `docs/ui/mockup_dealership_v2_confirm.png`.
Every screen (six menu pages, speedometer, minimap, controls hint, phone, dashboard screen, toasts, surge banner,
streak popup) takes its colours and fonts from `UI/Theme` and its parts from `UI/Kit`. Behaviour is unchanged:
the same remotes, and the server still checks everything.

| Where | File | Role |
|---|---|---|
| ReplicatedStorage/Shared | CarLook | paint, finish, rims colour, underglow and roof sign on a car model; one rule set for the road car (server) and the previews (client) |
| Services | ShowroomService | builds a display copy of every imported car into `ReplicatedStorage.CarPreviews` (clients can't see ServerStorage) |
| | VehicleService | now also paints the car you drive with its look (before, cosmetics were saved but never shown on the car) |
| StarterPlayerScripts/UI | Theme, Kit | tokens (Ink, Card, OffWhite, Sub, Amber, Mint, Red, Premium; Display + BuilderSans fonts) and parts (buttons, keycaps, tags, panels, stat segments, summaries, modal, design canvas) |
| | CarStage | a car in a ViewportFrame: drag to rotate, scroll or pinch to zoom, turns by itself when idle; "3D model not imported yet" for cars without a model |
| | Menu/* | Dealership (classes, turntable, stats vs your car, confirm card), Garage (look items preview on the car when you point at them), Driver Pass (tier road), Quests (trial, streak, daily / weekly, event), Leaderboards, Store |
| ServerScriptService/Tests | EconomySpec | three CarLook tests added |

Controls in the menu: **M** or gamepad **Select** opens and closes it; **Q / E** (LB / RB) switch tabs; **M** / **B**
goes back (Escape belongs to Roblox); **W A S D** move between classes and cars; **Enter** buys, drives or claims.
Gamepad users get a focus ring; keycaps change by themselves to the device you last touched, and hide on touch.
While the menu is open the car coasts (driving keys are held by the menu), but **E / Q** still accept or decline
an order, and the phone stays above the menu.

Known limits: rim **style** needs one mesh per style, which don't exist yet, so only the rim colour shows. The
layout is designed at 1680 x 910 and scales to the screen; on phones it is usable but tight (basic mobile layout).

### Studio checklist (menu)

1. Play. Output shows `[Showroom] N car previews ready` and `[Tests] N passed, 0 failed`.
2. Press **M**. The Dealership opens on your car's class with the car turning on the stage. Drag it, scroll to zoom.
3. **A / D** change car, **W / S** change class, **Q / E** change tab. A locked class shows the rank that opens it.
4. Pick a car you can afford, press **Enter**: the confirm card shows price, cash and cash after. **Enter** buys,
   **M** cancels. The tile gets "Owned" and the button says "Drive this car".
5. Garage: point at a paint: the car on the stage changes colour before you buy. Buy it, equip it, leave the menu:
   the car on the road has the same paint. Tuning still changes top speed (watch the speedometer).
6. Driver Pass, Quests, Leaderboards, Store: claim buttons work, "Claim all" works, the store shows "Coming soon"
   for items with id 0.
7. Gamepad: **Select** opens, LB / RB switch tabs, the focus ring is visible, **A** presses, **B** closes.
8. While driving with the menu open, an order still pops on the phone above it; **E** accepts it.


## Menu, HUD and GPS v3 (minimal)

Spec: the approved previews in `docs/ui/preview_v3_minimal/` (01-13). Rule of thumb: only the words a player
needs, amber only for the main action and the GPS route, a soft glow on the one most important button,
helper texts once, colour never alone (▲▼, ✓, lock icon). Phone first; PC uses the same parts.

| Where | File | Role |
|---|---|---|
| ReplicatedStorage/Shared | SettingsSchema (new) | settings fields, defaults, `Sanitize` (the server runs it on everything the client sends), "seen once" helper flags |
| | MathUtil | `FormatDistance(studs, units)`: m / km, or ft / mi when units is "mph" |
| | RoadGraph | `OneWay` node attribute (roundabouts): that node's links lead out only |
| ReplicatedStorage/Config | UISoundConfig (new) | the UI sound set (Tap, Tab, Toggle, Buy, Claim, Error, Open, Offer, Surge; Chime follows the GPS chime toggle) |
| Services | DataService | stores `profile.Settings` (sanitized; the client sends only changed keys) and counts sessions; a stale session lock now frees after 6 min (`GameConfig.DataStore.SessionLockTimeout`), and a save that lost its lock reports failure so Robux receipts retry |
| | MapBuilder | mixed test city: 3 one-way roundabouts (ring E, S, W), curved coast road + sand + sea, bendy outskirts road, 2 parks; publishes `ReplicatedStorage.MapShapes` for the minimap; warns if a map edit leaves a dead end |
| Controllers | SettingsController (new) | the player's settings on the client (`Get`, `Set`, `Changed`, `Seen`, `MarkSeen`) |
| | GPSController | kerb ring at the destination, small pin in the last 60 m, amber chevrons on the road ahead, soft chime before a turn, `Rerouted` signal |
| | HudController | turn card (arrow + distance), "Re-routing…", district name for 2 s, controls hint (first 2 sessions) |
| | VehicleInputController | phone drive pad (‹ › gas, brake, drift, view, exit); Settings can switch to the joystick |
| | CameraController | camera shake on hits (Settings: Camera shake) |
| | LiveOpsController | surge banner 3 s then a small pill; toasts with a colour dot |
| UI | Sound (new), Kit, Theme | sounds (respect Menu sounds volume), shared parts, map colours |
| | Minimap | water, parks and buildings; zoom Auto / Close / Far; soft surge glow |
| | Speedometer, Phone, Menu/* | the v3 minimal layouts |
| ServerScriptService/Tests | SettingsSpec (new) | Sanitize, drive-hint sessions, mph distances, one-way road links |

Settings (gear in the menu top bar): speed units, phone steering (buttons / joystick), camera shake, menu sounds,
GPS chime, minimap zoom, driving key hints.

### Studio checklist (v3)

1. Play. Output shows `[Tests] N passed, 0 failed` and no `[MapBuilder] road graph` warning.
2. Drive to a roundabout (east, south or west on the ring): traffic goes counter-clockwise, and the minimap shows
   the ring. Drive the coast road (south) and the outskirts road (west): the GPS does not call the gentle bends.
3. Take an order: the pickup pill shows distance and time; amber chevrons lead along the road; the turn card shows
   an arrow and the distance; a soft chime plays once before each turn; a pin shows over the kerb ring in the
   last 60 m. Leave the route on purpose: "Re-routing…" shows briefly.
4. Settings: mph changes the speedometer and every distance (ft / mi); Minimap zoom Close / Far stops the speed
   zoom; GPS chime off silences the chime. Leave and rejoin: the settings are kept.
5. Phone (Studio device emulator): drive pad buttons work, the minimap is top-left with the menu button under it,
   the turn card is right of the minimap. Settings > Phone steering > Joystick switches to the Roblox stick.
6. Menu pages: helper texts show once, then never again after a rejoin.

Known limits: a roundabout shows as two "turn right" cards (in and out), no "2nd exit" yet; the new roads have no
pavements or lamps, so riders there wait on the grass; the minimap draws buildings as unrotated rectangles.

## Weather and the guided first trip

| Where | File | Role |
|---|---|---|
| ReplicatedStorage/Config | LightingConfig | 4 time-of-day presets (24 min cycle) + `Rain`, an overlay on any of them; `Cycle.RainChance` per preset |
| | GameConfig | `Tutorial`: the first order's passenger, pickup / ride distances, offer time, ETA scale |
| Services | LightingService | rain darkens and greys the current preset, wets the asphalt (`Map/Roads` reflectance), thickens the clouds, turns lights on; `SetRain(on, seconds)` |
| | TripService | player attribute `FirstTrip` (no completed trips yet): that order is a Commuter, 1 rider, pickup within 400 studs, ride 500-900 studs, 60 s to accept, 1.6x the clock |
| StarterPlayerScripts/Controllers | RainController | drops around the camera while Workspace `Rain` is on (fewer on phones), led ahead of a moving car |
| | TutorialController | one line per step of the first trip: get your car, follow the arrows, stop at the drop-off, spend it in the menu |
| ServerScriptService/Tests | LightingSpec, TripSpec | the rain overlay; the tutorial config |

### Studio checklist (weather, first trip)

1. Play. `[Tests] N passed, 0 failed`.
2. **L** cycles Day, GoldenHour, Evening, Night, then toggles rain over the current time. Rain at night stays night.
   Rain: drops around you (also in first person, also at speed), shiny roads, grey sky, headlights and lamps on.
3. First trip: use a fresh profile (or set `Stats.Trips` to 0). On foot the tip says to get your car. In the car an
   order comes in about 4 s with 1 rider, close by. Tips change at pickup and drop-off; after the payout the tip
   points to the menu, then never shows again (also after a rejoin).

## AI traffic and police

| Where | File | Role |
|---|---|---|
| ReplicatedStorage/Config | TrafficConfig, PoliceConfig | traffic count (22, phones 9), lane offset, speeds; heat 1-3 (cars 2/3/4, roadblocks 0/1/2, speed 86/95/104), sight and escape times |
| | GameConfig | `Criminal.OffersEnabled = true`; the cash and EXP fine on a bust is gone |
| ReplicatedStorage/Shared | Traffic | lane geometry on the road graph (keep right, legs that join, corners), the traffic simulation, and right of way: at grid junctions with lights (`Shared/Signals`) only cars on the green axis go; elsewhere one road at a time holds a junction (3+ roads), the longest-waiting car goes next, cars on a roundabout before cars entering, at most 6 s (`MaxGreen`) while others wait |
| | BoxCar | placeholder bodies for traffic and police (anchored, moved with PivotTo) |
| Services | PoliceService | sirens on chasing cars (`PoliceConfig.Siren`, an original wail from `tools/make_siren.py`, asset 116534314214986 on the owner's account); the chase: starts on `GameEvents.PursuitStarted` (the crew boards), heat from time in sight, roadblocks on your route to the drop-off, escape = out of sight 4 s, bust = slow next to police 3 s -> `TripService.Bust` |
| | TripService | fires `PursuitStarted`; the drop-off only completes at heat 0; getaway crews never give up; `HasGetaway` |
| | ProgressService | a bust only tells you: no fare, no other penalty |
| Controllers | TrafficController | runs the traffic around your camera with local car bodies |
| | TripController | phone hint during a chase: "Lose the police ●●○", then "Out of sight 3" |
| ServerScriptService/Tests | TrafficSpec, PoliceSpec | lanes, no U-turns, counter-clockwise roundabouts, a 40 s headless traffic run on the real map; heat, escape, bust rules |

Traffic is local to each player: others don't see your traffic, the server sees none, so hitting traffic never
counts as a crash on a trip. Players and police take no part in right of way (traffic only stops for them when
they are in its lane), and police drive through traffic. Traffic lights stop AI traffic only: players and police
are not held (arcade driving).

### Studio checklist (traffic, police)

1. Play. `[Tests] N passed, 0 failed`.
2. Traffic: cars on every road, on the right-hand side, round the roundabouts counter-clockwise, slowing for
   corners, stopping behind your car. At a junction, cars from crossing roads wait at its edge and take turns;
   at a roundabout, cars entering give way to cars already on it. On the phone emulator there are fewer. Headlights glow at night.
3. Key 6, then accept the order and pick up the crew: 2 police cars come with flashing lights and sirens that get
   louder as they close in (roadblocks are silent). The phone hint
   says "Lose the police ●○○". The drop-off does not complete while they chase you.
4. Stay in sight about 20 s: "Heat 2 · roadblocks ahead", a third car and a row of police across a road ahead.
5. Break line of sight behind buildings: "Out of sight 4..1", then "You lost them. Head to the drop-off." Stop
   at the drop-off: the job pays (no rating).
6. Another getaway: stop next to a police car for 3 s: "Busted! The crew was arrested. No fare." Cash and EXP
   are unchanged.

## First-person cockpit (next update; `GameConfig.Camera.FirstPerson`)

| Where | File | Role |
|---|---|---|
| blender/scripts | cockpit_build.py, cockpits.json | cuts one source interior per class into a closed shell round the driver's eye (Economy, Comfort, Vintage, Luxury, Super) |
| | cockpit_bake.py | PBR bake (Poly Haven CC0 materials) into Wheel, Paint, Accent (tinted by the game), Glass, Shell1..n; writes `<Class>.glb` and `<Class>.json` (`--fast` for drafts) |
| | cockpit_gauges.py, cockpit_gauge_art.py | where the instrument panels sit (and the wheel rim's grip line), and the faces and needle drawn for them (Inter font, OFL) |
| | hands_build.py | gloves on the rim at 9 and 3, the Vintage stick pose, sleeves; `hands/Hands_<Class>.glb`, `hands.json`. Run after the bake and cockpit_gauges |
| | cockpit_render.py | driver's-eye review renders (`HANDS=1`, `HANDS=knob`, `GAUGES=<dir>`) |
| tools | cockpit_data.py | turns the json files into `Config/CockpitData` (the cockpit frame: studs, eye at the origin, -z forward) |
| | upload_models.py `cockpit`, `gauge` | uploads `<Class>` and `Hands_<Class>` (GLB) and the gauge PNGs (decals) to `ModelAssets.Cockpit` / `.Gauge` |
| Services | ModelLibrary | with FirstPerson on: loads them into `ReplicatedStorage.Cockpits.<Class>` (turned to face -Z, inert) and the gauge image ids as attributes on that folder |
| Controllers | CockpitController | draws the class's cockpit round the eye (CameraController.CockpitBase) on the driver's client only, hides the real car and avatar there, turns the wheel and hands, shifts (Vintage stick, Super paddles) on the engine sound's gears |
| UI | CockpitGauges | the live needles, arcs, rev bars, shift lights and numbers over each face |

Order after changing a cockpit: `cockpit_bake.py <Class>`, `cockpit_gauges.py <Class>`, `hands_build.py <Class>`,
`tools/cockpit_data.py`, then `upload_models.py cockpit <Class> Hands_<Class>`.

## City map (City Pack models)

| Where | File | Role |
|---|---|---|
| blender/scripts | convert_city.py, city.json | converts the City Pack models (Kenney City Kit, KayKit City Builder Bits; all CC0) to parts named by role (Wall, Trim, Dark, Glass, Accent, Brick, Paint, Roof, Plant) with a dark backing behind each window (WindowLit / WindowDark) and a Pivot on the ground centre |
| | build_landmarks.py | the one-off originals still in use: Pier, Skytrain, ClockTower (no download fit the pier deck, the viaduct's track or the clock tower's look) |
| | convert_textured.py, textured.json | downloaded models that keep their own textures: the Quaternius Stylized Nature MegaKit (CC0: trees `Leafy_*`, conifers `Conifer_*`, shrubs, boulders; cut to a triangle budget per tree) and CC BY Sketchfab models listed with their credits in `textured.json` (Bank, Hospital, PoliceStation, FireStation, Stadium, FerrisBase, FerrisWheel, Carousel, CircusTent, School, Mall, Terminal, ControlTower, Airliner, palms, the CartoCity Pack `Carto_*` buildings, the `Street_*` props: planter, bench, bin, hydrant, bike rack, bikes, mailbox, news stand, bus stop, hot-dog cart, plaza fountain). Entry options: `keep` (part-name regex), `crop` / `floor` (cut a diorama's base plate: x0,x1,y0,y1 fractions and a height fraction), `recolour` (tone a garish plain colour down, by hex). Parts: `Tex` (textured), `Col<RRGGBB>` (plain colour, painted from the name), `Pod` (a Ferris gondola), Bark / Leaves / Flowers / Rock |
| | preview_city.py | review sheets (front, rear, street close-up) in the game's colours |
| tools | upload_models.py `city` | uploads them; ids land in `Config/ModelAssets` (`City`) |
| ReplicatedStorage/Shared | CityParts | colours a model by part name from a district palette; real glass; lit windows and Neon Market accents glow at night (`SR_NightGlow`) |
| Services | ModelLibrary | loads the city models into `ServerStorage.CityModels` (`PrepareCity`: anchored, no collision, pivot on the ground) |
| | MapBuilder | places them: block rows facing all four streets per district (Neon Market shops, Old Town terraces, Downtown towers in the core and offices outside), coast villas, palms and the pier, the airport (kerb loop, terminal, tower, hangars, apron with two parked airliners, runway); the landmarks: the Bank (block 3_3, across the avenue from the Hub), the Mall and its plaza with a fountain (block 4_2), Old Town's canal through block row 4 (water, quay walls, railings, a bridge at each avenue), Downtown's skytrain viaduct over the x = 592 avenue with its station and a parked train; one invisible box collider per building round its solid mass (awnings and canopies stay out of it); pavements carry planters and kerb props (`kerbside`: bike racks, bikes, mailboxes, news stands, hot-dog carts), not trees: trees stand only in parks, plazas and gardens. Downloaded landmarks without a sign band get their name on a post sign (`postSign`). A model that fails to load falls back to the greybox |
| | MapBuilder (belt, outside) | the band between the grid and the ring: pavements along every road, building rows facing them per half (`BELT`: shops, offices, terraces, works, suburban houses), forecourts, two SURGE FUEL petrol stations (NW, SE), car parks, a container yard, solar panels, pitches, water towers, tree clumps; car parks in the block courtyards (gardens in Old Town). Outside the ring: verge trees, lamps on the ring, connectors, coast road and expressway, billboards, farmland and a farm, wind turbines, the airport car park and RIDESHARE PICKUP sign, a teaser skyline (Skyline Heights, coming soon), mountain ranges north, west and east, surf and umbrellas on the beach. Each roundabout has its own centrepiece (east: amber obelisk, south: fountain and palms, west: wind turbine) and chevron boards; the belt car parks have a driveway from the connector; a mast with a SURGE RUSH banner marks the Hub. New scenery uses its own random generator (`rng2`), so the older districts keep their buildings, and keeps off roads, buildings and paved ground (`blocked`) |
| | MapBuilder (junctions) | zebra crossings on every grid junction arm; a traffic light per arm at junctions with 3+ arms (`SR_Signal`, attribute `Axis`) |
| ReplicatedStorage/Shared | Signals | traffic light timing from the server clock: north-south and east-west take turns (green 9 s, amber 2.5 s, all red 1 s) |
| Controllers | SignalController | lights the heads on each client |
| Services | MapBuilder (lively pass) | `buildLively`, built last with its own generator (`rng3`) so nothing older moves: skytrain terminal sheds at both ends with amber under-deck strips, canal culvert portals, a Skyline Heights site (hoarding, gate, tower cranes), Neon Market gateway arches (coral, teal, amber neon) and lantern lines, canal footbridges and cafe tables, a pier lighthouse, surf shacks, sailboats and rock headlands, runway edge lights, a windsock, fuel tanks, two airport `JumpRamp`s, a container-yard gantry, expressway sign gantries, a pond with a dock and grass hills, country-road chevrons, a covered bridge, a farm driveway to the ring, hay bales, diagonal park shortcuts with an amber ring, roundabout lane dashes, Hub planters, meadows and foothills. Street-furniture poles (lamps, signal heads, billboard legs, sign posts, chevrons) are pass-through (`decor`): cars drive through them |
| | MapBuilder (even city) | the belt loop (`LOOP_V`, nodes `l_*`): a two-lane street round the city halfway out to the ring road, crossing the four connectors, with pavements, lamps, street trees and a building row on each side (`BELT` `loopIn` / `loopOut`), so the band reads as neighbourhood streets; past the loop the outer band holds the car parks (`LOT_V`), the yard and solar farm, ponds and allotment gardens (`BELT` `nature`) and woods. Trees are grouped (`scatter`): woods where the noise is high, open meadow with a lone tree elsewhere; windbreaks along the fields and an orchard by the farm. Four open blocks (`OPEN_BLOCKS`): Neon Market's night market, Old Town's garden square, the Downtown stadium and a Downtown plaza. Downtown's tallest towers stand on the blocks by `PEAK` (beside the Hub), shorter ones round them |
| | MapBuilder (`deckChain`) | the expressway deck: each bend is a short arc of mitred pieces whose corners are shared, so a deck that climbs while it turns is one seamless surface; parapets and edge lines follow the widened outside of a bend. `fillJunctionGap` fills the sliver where a curved road meets a square junction at an angle |
| Controllers | SkytrainController | runs the tagged `SR_Skytrain` along the viaduct on a timetable from the server clock (station, north end, station, south end; 40 studs/s, 10 s dwell), the same on every client |
| | SurgeBeamController | a tall amber beam over the live surge zone (`LiveOps` `SurgeCenter`): faint while a surge is coming, pulsing while it is on |
| | AmbientController | flies this client's copy of the tagged `SR_Flight` airliner (path in Shared/FlightPath: in over the west range, touch down, roll out, turn, wait, take off and climb away, then a 15 s gap out of sight; 168 s a cycle, from the server clock), sails the `SR_Boat` sailboats round their circles, turns the `SR_Spin` Ferris wheel once every `Period` seconds round its `Axle` (its `Pod` gondolas hang upright from their hinges), and on phones removes every other `SR_Thin` tree of the outer woods from its own copy, and plays the city's background sounds (Config/AmbienceConfig: a city bed everywhere, surf from the shoreline point nearest the camera), scaled by the "City sounds" setting |
| Services | MapBuilder (atmosphere) | tree kinds by place in `tree()`: conifers take about half the trees past the city edge, broadleaf trees everywhere else; shrubs in the parks and the garden square, boulders in the parks and at the woods' edges (textured CC0 models from `convert_textured.py`, Quaternius Stylized Nature MegaKit; palms from Sketchfab, CC BY); wall textures by district in Shared/CityParts (`WALL_MATERIAL`: plaster in Old Town, the coast and suburbs, concrete for industry and the airport; brick and slate roles); the brighter Day and Golden Hour presets in Config/LightingConfig. The flying airliner is ghost parts (nothing to hit on the runway) and streams to every client (`Persistent`) |
| | MapBuilder (street life) | `streetLife` (own generator `rng4`): on every grid block side a bench facing the road and a litter bin or, every fourth side, a bus shelter (downloaded `Street_*` models, primitives as the fallback), between the planters and clear of the lamps; a hydrant by every other side's kerb; all ghost parts. Benches and shelter seats are tagged `SR_Bench`, the night market's counters `SR_Stall`; each block's pavement loop is published as a `Walk_<i>_<j>` attribute on Map.Props |
| | MapBuilder (building detail) | `buildingDetail` (own generator `rng5`): rooftop kit (AC unit, water tank, antenna mast or roof garden) on about a third of the shops, rows, offices and towers, a billboard with a made-up advert on up to 14 low roofs, and a blade sign with a shop name off about a third of the shop and row fronts; all ghost parts. Where they go comes from Config/CityRoofs, generated by `blender/scripts/roof_spots.py` from the exact meshes (level 7 x 7 roof spots, a 15 x 4 billboard strip, the shop front 9 up): re-run it after changing a building model |
| | MapBuilder (landmarks) | `ROW_LANDMARKS`: the Bank (3_3), City Hospital (5_2), Police Station (3_4), Fire Station (1_3) and Surge City School (1_5) centred on their block's north row (downloaded models carry their own signs; the script-built School gets its sign text on its Accent band); Surge Stadium with its car park on block 5_1, the Clock Tower in Old Town's garden square, and a Ferris wheel on the beach east of the pier (the wheel is ghost parts tagged `SR_Spin`, turned by AmbientController). Each one and the Mall has an invisible anchor tagged `SR_Landmark` with a `Place` name: TripService sends 30% of pickups and drop-offs (`Dispatch.LandmarkChance`) to the kerb of the road nearest a landmark in range, and the phone and GPS show its name |
| Services | CityDressing (dressing) | round 2, kept out of MapBuilder (near its 200-local limit) and on its own generator: `Ground` (pavement material per district, manholes and patches, terrain colours), `Block` (`OPEN_BLOCKS` `eats`: the Food Corner, `yard`: the Neon Yard), `Beach` (lifeguard towers, umbrellas, loungers, a volleyball net, a marina with boats), `Facades` (neon tube signs on Neon Market shops, LED screens on tall Downtown towers), `Poster` (an uploaded image on a part face, used by the billboards). Art: `tools/make_art.py` draws original adverts, murals and screens (made-up brands only) into `blender/exports/art`; `upload_models.py art` uploads them as decals (`ModelAssets.Art`), and ModelLibrary resolves each to its image id at start. Sky and cloud colours per preset: Config/LightingConfig |
| Services | Island | round 3, called from MapBuilder.Build right after the coast road: the Surge Bay Bridge (nodes `bay_1`..`bay_5`), a 2+2-lane suspension bridge from the coast road node nearest x = -448 south across the sea (deck up to 30, towers 92 high, main cables, hangers, parapet lamps, cable lights; the structure is in Map.Props, only the deck in Roads), a causeway to Lookout Isle's junction (`isle_J`) and a narrow hill road round both sides of the hill (`isle_E1..E5`, `isle_W1..W5`, 9%) to the Lookout Point plaza on top (`isle_V`, facing the city). The island's ground is written with WriteVoxels from a height field (beach, a plateau under the plaza, an embankment under each hill road just below its deck), so terrain never pokes through a road. Trees, palms, a lighthouse, a `Lookout Isle` landmark by the junction (rider spots on the flat `isle_J`-`isle_E1`/`W1` edges). The sea now runs to z = 4000. The junction sits 110 past the bridge's foot: traffic needs that much to stop before a junction |
| Services | StuntService (new) | round 4: stunts and Surge coins. Samples each driver every 0.1 s on the server (DriverSeat occupant, a ground ray) through Shared/Stunts: a **jump** (0.35 s+ with no wheel near the ground, 15+ studs, taking off at 30+) and a **drift** (1.5 s+ at 35+ with 18°+ between heading and travel) pay `StuntConfig.Reward(rank)` ($25 / 5 EXP at rank 1 to $100 / 20 EXP at rank 10), at most one paid stunt a minute (one "next bonus in N s" reminder). A **near miss** is spotted by the client (TrafficController: within 5.5-10 studs of a traffic car at 40+ relative speed) and claimed with `StuntClaim`; the server only pays it if you are driving at 40+ by its own measure, 2 s apart, under the same cooldown (traffic is client-side, so this is the one stunt the server cannot see; the pay cap keeps a faked claim to $100 a minute). **Coins**: parts tagged `SR_Coin` (`CoinId`, `District`); passing within 12 studs (a swept segment, car or on foot) saves `profile.Coins[id]`, and all 10 of a district's coins grant its `paint_coin_<district>` paint (Notify `Coin`) |
| Shared | Stunts (new) | pure stunt detection (`New`, `Step(state, dt, grounded, pos, vel, look)` -> kind, size); a jump of 60+ studs in one sample is a respawn and resets it. Tests: StuntSpec |
| Config | StuntConfig (new) | stunt thresholds, cooldown, pay by rank, coins per district, coin districts and their paints. Six Collect paints in CosmeticsConfig (Source `Collect`, the Garage shows the hint) |
| Controllers | CoinController (new) | spins the coins within 400 studs on this client and hides the ones you have found (`ProfileController.Profile.Coins`) |
| Services | CityDressing: StuntYard, Coins | round 4: the Stunt Yard on the airport apron (z -2470): a big kicker, a kicker + landing ramp pair (`JumpRamp`, `LandingRamp`), a drift pad with a dashed ring, cones and tyre stacks, signs. `Coins()` places 10 coins per district (seeded, so every server is the same): special spots first (ramp tops, the bridge, the island), then flat open ground or low pavement blocks 140+ apart with car-sized room round them. Terrain is read from its voxels, not raycast (new terrain has no collision yet) |
| Controllers | PedestrianController | people on this client only: walkers round the pavement loops of the blocks near the camera (40, 18 on phones; Shared/Pedestrians), people sitting on about half the benches and shopping at about half the stalls nearby (18, 8 on phones); ghost parts posed with one `BulkMoveTo` a frame, so cars pass through them |

Districts come from the `DistrictAnchor` parts (`MapBuilder` `ANCHORS`): Neon Market north-west, Old Town
south-west, Downtown east, Airport north and Coast south of the ring. To add a model: an entry in `city.json`
(convert with `convert_city.py <Name>`, check the sheet), upload it, add it to a set in `MapBuilder.SETS`, then run
`tools/make_credits.py` (a CC BY model needs its Poly Pizza name as `credit_name`). A model that keeps its own
textures goes in `textured.json` (with its credit, copied from the download's LICENCE.json) and is converted with
`convert_textured.py <Name>`.

## Audit wave 1 (Dec 2026)

| Where | What changed |
|---|---|
| VehicleService | player cars, and whoever sits in one, are collision group `PlayerCars`: they pass through each other (no ramming, no blocked pickups) and still hit the world, traffic and police |
| TripService | crash check ignores `Workspace.Vehicles`; crashes are weighted by Toughness (`100 / Durability`), so the stat and Armor tuning finally do something |
| ArcadeChassis | wheel rays use the body's collision group, so another player's car is never ground |
| VehicleInputController | touch players get a reset button (↻) when the car is tipped (>35°) or stuck (gas held, not moving, 2 s); above 80 studs/s the client asks to stream the road 2 s ahead |
| GPSController | the turn chime sounds ~2.2 s ahead (`max(80, speed × 2.2)` studs), not a fixed 80 |
| default.project.json | `StreamingIntegrityMode = MinimumRadiusPause`, `StreamingMinRadius = 256` |
| MapBuilder | road markings, sheet-thin trim (<0.3) and small decor (<7) cast no shadow: 23,217 → 19,451 shadow casters |
| Store | Car Radio pass hidden until the radio and its tracks exist (shown again since "Car Radio" below) |


## Audit wave 2 (Dec 2026)

| Where | What changed |
|---|---|
| CarSoundController, Config/CarSoundConfig | engine (pitch through 5 fake gears, louder on the gas), tyre squeal (from the sideways slide), crash thump (flat speed drop ≥30 in 0.15 s; not on landings or resets). Other players' driven cars play their engine within 220 studs. "Car sounds" slider in Settings. Sounds are original, made by `tools/make_car_sounds.py` |
| ArcadeChassis | drift assist: on the handbrake above 15 studs/s the car holds a slip of steer × 32° by itself (auto counter-steer); steering sets the arc, letting go straightens it. On the gas the handbrake drag is 10 (not 30) and 60% of the scrubbed sideways speed comes back as forward speed, never past top speed. A drift of 0.8 s+ ends with +8% speed over 1 s. Replay: every car holds 26–31° for 3 s with no speed loss |
| StuntConfig | `DriftTime` 1.5 → 2 s (drifting is easier now) |
| GameConfig.Trip | drop-off: radius 20 (was 16), speed ≤ 8 (was 1.5), hold 0.4 s (was 1.5) |
| PassengerConfig, TripMath, TripService | rider moods on 40% of rides (not getaways or the first trip), shown on the order card: In a hurry (ETA ×0.85, +50% of fare × how early), Car-sick (stricter rating, +20% for no bumps), Thrill seeker (+30% for a stunt). Any rider: the first stunt during a ride adds +10% at the drop-off, outside the stunt cooldown. Mystery Rider from rank 1 |
| GameEvents, StuntService | `GameEvents.Stunt(player, kind)` fires for every stunt the server sees |
| VehicleInputController | touch pad scales with the screen (0.85–1.3×); EXIT moved above VIEW and needs a 0.6 s hold above 5 studs/s |

MON-02 (car bodies shaped like real cars): keep Vireo P, Stallion 67, Kessel 88/S5 and Regent S out of the icon,
thumbnails and ads; store art uses the starter car. Reshaping their grilles and lights is not done.

## Audit wave 3 (Dec 2026)

| Where | What changed |
|---|---|
| CarFxController | own car: brake lights glow while braking; rear-wheel tyre smoke and skid marks when sliding over 12 studs/s on the ground (off in Saver). Client only: other players don't see them |
| SettingsSchema, SettingsController | "Steering response" (0.7–1.3× steer speed) and "Graphics: Normal / Saver". Saver: 55% traffic, 45% walkers, no FOV kick, no smoke or skid marks |
| ArcadeChassis | landing damper: after 0.3 s+ in the air, upward bounce is capped at 4 studs/s for 0.35 s |
| VehicleService | tall hats/accessories that poke through the roof hide while seated (restored on exit). Fly check: no ground within 25 studs for 3 s returns the car to its last grounded spot. Abandoned cars (empty, owner 150+ studs away, not on a trip or wanted) despawn after 90 s |
| TripService | `OnTrip` player attribute while a trip runs (VehicleService reads it) |
| docs/store/description.md | store hook "Pick up riders. Outrun the cops. Buy your dream car." + description and thumbnail order |

By hand: set **Max players 16** (Creator Dashboard > Places > Configure > Server size; the Open Cloud key can't).
Studio checks: walk 10 trips and note any 15 s+ with nothing happening (CITY-01); open every menu on a gamepad
(UI-02); feel the landing damper, Saver mode and the fly check off-road. Cloud test runs can't raycast terrain,
so the fly check was only proven on roads there (live servers hit terrain like the chassis does).

## Car Radio

The Car Radio pass (99 R$) plays one of 3 original stations while you drive your own car: Surge FM (synthwave),
Neon Lo-Fi and Coast Drive (funk-house), each a seamless 80-95 s loop made by `tools/make_radio.py`
(`venv/bin/python -I tools/make_radio.py OUTDIR`, then ogg + upload as Audio; ids in `Config/RadioConfig`).
N, right-stick click (R3) or the pad's FM button steps through the stations and off; "Radio" volume in Settings.
Stations play from server time, so everyone hears the same spot. Owning the pass is read from the
`Pass_CarRadio` attribute (client only: a cheat gets music, nothing else). Before creating the pass ID,
listen to all three in Studio.
