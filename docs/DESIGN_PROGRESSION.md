# Surge Rush: career, cars, money and live ops

Decided Dec 2026. Numbers live in the configs; this file explains **why** they are what they are.
Pacing model: `tools/pacing.py`. Config cross-check: `tools/check_config.py`.

## 1. Goals

1. **Fun in the first 15 minutes, still something to chase at 100 hours.**
2. **Fair.** Robux never buys rank, a car class or a stat. No loot boxes. A free player can own every cash car.
3. **Earns steadily.** Several small, honest purchases (season pass, looks, convenience) instead of one paywall.
4. **Cheap to keep alive.** One person can run a 2-week update cadence by editing configs.

## 2. The career (ranks)

10 ranks, about **59 h** to the last one (Ascendant), then endless **Ascendant Levels** (~5 h each) for prestige.
Ranks are the career, not the car list:

- every rank opens something (a car class, a district, a passenger type, police tier),
- every rank pays a one-off **rank-up cash gift** (sized to help buy into the new class),
- every rank is split into **tiers**, each paying a little cash, so the bar always moves,
- from rank 2 a short **promotion trial** (a skill check, not a grind) and from rank 4 a **minimum rating**.
  EXP earned while a trial is pending is banked (up to 25% of the next rank), so nothing is wasted.

Why 10 ranks: few enough that each one feels like an event, enough to spread unlocks over ~60 h.
Hours per rank grow from 15 min to 18 h, the curve most long-lived Roblox games use.

## 3. Cars: dealership + classes

| Class | Opens at | Cars | Price range | What makes it different |
|---|---|---|---|---|
| Economy | rank 1 | 5 | free – $23k | cheap to tune, forgiving passengers |
| Comfort & SUV | rank 2 | 5 | $30k – $68k | tough vs police rams, +5% fares |
| Vintage | rank 4 | 5 | $70k – $140k | +20% EXP, no screen (phone GPS) |
| Luxury | rank 5 | 5 | $110k – $260k | VIPs twice as often, better tips |
| Super | rank 8 | 4 | $280k – $470k | fastest, +10% fares, fragile |

Why a dealership instead of "pick 1 of 3 cars at rank-up":
- players choose *what* to save for, so cash always means something;
- a new car is one config row plus a model, which makes it the cheapest content to ship;
- classes trade off, so an older car stays useful (Vintage for EXP, Comfort for getaways).

Owning all 24 cash cars takes about **135 h** for both a "collector" and a "chaser" play style. The longest single save is ~19 h, for the last Super.
The shortest is under an hour. Real-car models are debadged and renamed (see `docs/CAR_CANDIDATES.md` for sources and licences).

**Mastery** (per car, 20 levels): a reward every 2 levels, so driving many cars is rewarded, not only the best one.
**Tuning** (per car): Engine / Armor / Comfort, 10 levels each, priced by class. Small, capped bonuses.

## 4. Money (Robux), fair by design

| What | Price (R$) | Notes |
|---|---|---|
| Driver Pass Premium | 449 | reward on every tier + the season car at tier 50 (class-equal stats) |
| Pass + 15 tiers | 999 | |
| +1 tier | 59 | |
| VIP (game pass) | 399 | +20% trip **cash** (not EXP), title, VIP lounge at the Hub (map) |
| Paint Studio (game pass) | 249 | matte + pearl finishes on every car |
| Car Radio (game pass) | 99 | **needs licensed or original music before launch** |
| Showroom (game pass) | 149 | show 3 cars at your Hub spot |
| Cash packs | 49 – 1,399 | 5k – 250k; a shortcut, never exclusive |
| Underglow, horn | 79 – 149 | looks only |
| Streak Saver | 25 | keeps a login streak after 2+ missed days |
| Event car | 299 | earnable with event tokens in ~8–10 h; Robux is the shortcut |
| Private servers | 100 / month | |

Plus Premium Payouts (time Roblox Premium members spend in game), which need nothing from us.
Store page prints the rule: *ranks, car classes and car stats can't be bought.*

## 5. Retention

| Loop | Length | System |
|---|---|---|
| Moment | 3–5 min | a trip; surge district every 15–25 min (2x fares, 1.5x EXP) |
| Session | 30–60 min | 3 daily quests, tier bars, mastery |
| Day | | login streak (7-day cycle, one missed day forgiven) |
| Week | | 3 weekly quests, 4 weekly leaderboards (cash, sign, title rewards), weekend Rush Hour |
| 2 weeks | | event: tokens, event quests, an event car, Hub decorations |
| 6 weeks | | Driver Pass season |
| Long term | | ranks → Ascendant Levels, all cars, mastery 20 on favourites |

**Update cadence (one person):** every 2 weeks, ship 1 event (config + decor) or 1–2 new cars. Every 6 weeks, ship a new pass season.
Every update makes the game feel alive, and most need no new code.

## 6. Player passengers (post-launch, not built)

Players ride with each other: one player calls a ride, another player drives.

- **Why later:** it needs enough players online at once. A rider waiting 3 minutes is worse than an NPC rider now.
- **Plan:**
  - a "Ride with a player" button on the phone;
  - the server matches you to a nearby driver who has opted in;
  - the rider rates the driver, and that rating counts double;
  - the rider earns a small "passenger" quest reward.
  - The data shape is the same as an NPC trip (`GameEvents.TripCompleted` summary) plus `RiderUserId`.
- **Guardrails:**
  - opt-in on both sides;
  - riders can leave at any time;
  - no chat requirement;
  - rate limits to block farming with an alt account (no reward from the same pair more than 3 times a day).
- **Turn it on** when concurrent players in a server reliably exceed ~12.

## 7. What must be true at launch

- Done in code (verify in Studio): TripService fires `GameEvents.TripCompleted` with the summary fields used by `ProgressService.onTrip` and `Shared/Objectives` (VehicleId, PassengerId, Stars, OnTime, EtaFraction, Km, Crashes, Fare, Tip, BaseExp, StartDistrict, EndDistrict, Surge, Criminal, plus Rated: false for riders who don't rate, such as getaway crews).
- MapBuilder places one `DistrictAnchor` part per launch district (`ANCHORS`); later districts add theirs.
- Creator Dashboard ids are filled in `MonetizationConfig` and `LiveOpsConfig` (items with id 0 show "Coming soon").
- One `DistrictAnchor`-tagged part per district in the real map (orders, surge and the minimap ring use them).
- `Tests/RunAll` passes in Studio: `[Tests] N passed, 0 failed`.
- Credits for every CC-BY model in the in-game credits screen and on the game page (format and list: `docs/CAR_CANDIDATES.md`, "Credits we must show").
