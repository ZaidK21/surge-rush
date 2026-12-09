# Surge Rush progression + economy model (v2, dealership design, 2026-12-04).
# Re-run after changing any number:  python3 tools/pacing.py
#
# What it checks:
#   1. Hours to reach each rank (target: Ascendant in 50-70 active hours).
#   2. A simulated player who rides, does quests, spends part of the cash on tuning and
#      cosmetics, and buys the cheapest car they can. It prints when each car is bought,
#      so we can see that a new car arrives every ~1-3 h early and every ~4-8 h late,
#      and that the full collection takes ~2x the time to max rank (long-term goal).
# Mirrors: RankConfig, VehicleConfig (prices), GameConfig.Progression, QuestConfig.
import math

TRIPS_PER_HOUR    = 30      # ~2 min per order incl. waiting, pickup, drive, drop-off
BASE_TRIP_EXP     = 30
AVG_TRIP_BONUS    = 1.2     # 5-star / special passenger / on-time bonuses on average
QUEST_EXP_PER_HR  = 1220    # dailies + weeklies at ~1 h/day
BASE_TRIP_CASH    = 230     # base 50 + ~1.5 km * 120/km
RATING_MULT       = 1.1
QUEST_CASH_PER_HR = 4650
SURGE_BONUS       = 1.08    # surge districts pay 2x for 3 of every ~20 min, if the player chases them ~50%
SCALE_PER_RANK    = 0.15
RANKUP_CASH = [0, 5000, 7500, 10000, 15000, 20000, 25000, 40000, 50000, 75000]  # RankConfig.RankUpCash
SPEND_ON_EXTRAS   = 0.30    # share of income going to tuning, paint, wheels (not cars)

PAYOUT = [1.00, 1.12, 1.25, 1.40, 1.58, 1.78, 2.00, 2.25, 2.55, 2.90]
HOURS  = [0.25, 1, 2, 3.5, 5, 7, 9.5, 13, 18]          # hours spent IN rank r before promotion
TIERS  = [1, 2, 3, 3, 4, 4, 5, 6, 7]
NAMES  = ["Novice", "Initiate", "Apprentice", "Adept", "Vanguard", "Champion", "Paragon",
          "Grandmaster", "Mythic", "Ascendant"]

# Car classes: (unlock rank, [prices]) — must match VehicleConfig.
CLASSES = {
    "Economy": (1, [0, 8000, 12000, 17000, 23000]),           # first is the free starter
    "Comfort": (2, [30000, 38000, 47000, 57000, 68000]),
    "Vintage": (4, [70000, 85000, 100000, 120000, 140000]),
    "Luxury":  (5, [110000, 140000, 175000, 215000, 260000]),
    "Super":   (8, [280000, 340000, 400000, 470000]),
}
CLASS_ORDER = ["Economy", "Comfort", "Vintage", "Luxury", "Super"]


def nice(x):
    step = 50 if x < 2000 else 500 if x < 20000 else 1000
    return int(round(x / step) * step)


def exp_per_hr(r):
    return (TRIPS_PER_HOUR * BASE_TRIP_EXP * AVG_TRIP_BONUS + QUEST_EXP_PER_HR) * (1 + SCALE_PER_RANK * (r - 1))


def cash_per_hr(r):
    s = 1 + SCALE_PER_RANK * (r - 1)
    return (TRIPS_PER_HOUR * BASE_TRIP_CASH * PAYOUT[r - 1] * RATING_MULT * SURGE_BONUS) + QUEST_CASH_PER_HR * s


print("== Ranks ==")
print(f"{'Rank':<12}{'hrs':>6}{'cum h':>7}{'EXP/hr':>8}{'ExpToNext':>11}{'tiers':>6}{'h/tier':>7}{'cash/hr':>9}")
cum = 0.0
rank_start = [0.0]
for r in range(1, 11):
    if r < 10:
        h = HOURS[r - 1]
        cum += h
        rank_start.append(cum)
        print(f"{NAMES[r-1]:<12}{h:>6}{cum:>7.2f}{exp_per_hr(r):>8.0f}{nice(h*exp_per_hr(r)):>11}{TIERS[r-1]:>6}"
              f"{h/TIERS[r-1]:>7.2f}{cash_per_hr(r):>9.0f}")
    else:
        print(f"{NAMES[r-1]:<12}{'-':>6}{cum:>7.2f}{exp_per_hr(r):>8.0f}{'(levels)':>11}{'':>6}{'':>7}{cash_per_hr(r):>9.0f}")
print(f"Hours to Ascendant: {cum:.1f}  (target 50-70)")
print("Legend level EXP (~5 h each):", nice(5 * exp_per_hr(10)))
assert 50 <= cum <= 70, "rank pacing out of the 50-70 h target"


def rank_at(t):
    r = 1
    for i, s in enumerate(rank_start):
        if t >= s:
            r = i + 1
    return min(r, 10)


def simulate(strategy):
    """strategy 'collector': cheapest affordable car in any unlocked class.
    'chaser': saves for the cheapest car in the best class unlocked."""
    shop = sorted([(p, cls, ur, i + 1) for cls, (ur, ps) in CLASSES.items() for i, p in enumerate(ps) if p > 0])
    wallet, t, dt, log, last_r = 0.0, 0.0, 0.05, [], 1
    while shop and t < 400:
        r = rank_at(t)
        if r != last_r:
            # rank-up gift + the tier rewards paid inside the rank just finished
            # (ProgressService: ExpToNext / Tiers * 0.25 for each tier after the first)
            prev = r - 2
            tier_cash = nice(HOURS[prev] * exp_per_hr(prev + 1)) / TIERS[prev] * 0.25 * (TIERS[prev] - 1)
            wallet += RANKUP_CASH[r - 1] + tier_cash
            last_r = r
        wallet += cash_per_hr(r) * (1 - SPEND_ON_EXTRAS) * dt
        t += dt
        unlocked = [it for it in shop if r >= it[2]]
        if not unlocked:
            continue
        if strategy == "chaser":
            best = max(CLASS_ORDER.index(it[1]) for it in unlocked)
            target = min(it for it in unlocked if CLASS_ORDER.index(it[1]) == best)
        else:
            target = min(unlocked)
        if wallet >= target[0]:
            wallet -= target[0]
            shop.remove(target)
            log.append((t, target[1], target[3], target[0], r))
    return log, t


for strategy, title in (("collector", "buys the cheapest car they can afford"),
                        ("chaser", "saves for the best class they have unlocked")):
    log, t = simulate(strategy)
    print(f"\n== Simulated {strategy}: {title} ==")
    prev = 0.0
    for (tt, cls, idx, price, r) in log:
        print(f"  {tt:6.1f} h  rank {r:>2}  {cls:<8} #{idx}  {price:>9,}  (+{tt-prev:4.1f} h)")
        prev = tt
    gaps = [b[0] - a[0] for a, b in zip([(0,)] + log, log)]
    firsts = {}
    for (tt, cls, *_rest) in log:
        firsts.setdefault(cls, tt)
    print(f"  All {len(log) + 1} cars at {log[-1][0]:.0f} h. Longest wait {max(gaps):.1f} h. "
          f"First car of each class: " + ", ".join(f"{c} {firsts[c]:.0f} h" for c in CLASS_ORDER if c in firsts))
total = sum(p for _, (_, ps) in CLASSES.items() for p in ps)
print(f"\nCollection value {total:,}")
