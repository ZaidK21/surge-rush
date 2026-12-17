# Cross-checks the Luau config files without Roblox: every id that one config points at
# must exist in another, and prices/EXP must match the pacing model.
#   python3 tools/check_config.py        (exit code 1 on any problem)
import os, re, sys, importlib.util, io, contextlib, subprocess

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CFG = os.path.join(ROOT, "src", "ReplicatedStorage", "Config")
errors = []


def read(name):
    with open(os.path.join(CFG, name + ".lua"), encoding="utf-8") as f:
        return f.read()


def err(msg):
    errors.append(msg)


# ── Collect definitions ────────────────────────────────────────────────────────
veh_src = read("VehicleConfig")
vehicles = {}
for m in re.finditer(r'add\(\{ Id = "([^"]+)", DisplayName = "([^"]+)", Class = "(\w+)", Price = (\d+)(, RobuxOnly = true)?, ModelName = "(\w+)".*?InteriorTheme = "(\w+)"', veh_src, re.S):
    vehicles[m.group(1)] = dict(name=m.group(2), cls=m.group(3), price=int(m.group(4)), robux=bool(m.group(5)), theme=m.group(7))
classes = dict((m.group(1), int(m.group(2))) for m in re.finditer(r'(\w+) = \{ DisplayName = "[^"]+",[^\n{}]*?\bUnlockRank = (\d+)', veh_src))

cos_src = read("CosmeticsConfig")
cosmetics = set(re.findall(r'add\(\{ Id = "([^"]+)"', cos_src))
for m in re.finditer(r'\{ "(\w+)", "[^"]+", "[0-9A-F]{6}" \}', cos_src):
    cosmetics.add("paint_" + m.group(1))
for m in re.finditer(r'\{ "(\w+)", "[^"]+", \d+ \}', cos_src):
    cosmetics.add("rims_" + m.group(1))
for m in re.finditer(r'\{ "(\w+)", "[0-9A-F]{6}" \}', cos_src):
    cosmetics.add("glow_" + m.group(1))
pass_keys_in_cos = set(re.findall(r'PassKey = "(\w+)"', cos_src))
product_keys_in_cos = set(k for k in re.findall(r'ProductKey = "(\w+)"', cos_src) if not k.endswith("_"))
for m in re.finditer(r'\{ "(\w+)", "[0-9A-F]{6}" \}', cos_src):  # ProductKey = "Underglow_" .. name
    product_keys_in_cos.add("Underglow_" + m.group(1))

mon_src = read("MonetizationConfig")
passes = set(re.findall(r'^\t(\w+) = \{ Id = \d+, Robux', mon_src.split("MonetizationConfig.VipCashBonus")[0], re.M))
products = set(re.findall(r'^\t(\w+) = \{ Id = \d+, Robux', mon_src.split("MonetizationConfig.Products")[1], re.M))

themes = set(re.findall(r'^\t(\w+) = \{', read("InteriorThemes"), re.M))
rank_src = read("RankConfig")

# ── Checks ─────────────────────────────────────────────────────────────────────
if len([v for v in vehicles.values() if not v["robux"]]) != 24:
    err(f"expected 24 dealership cars, found {len([v for v in vehicles.values() if not v['robux']])}")
for vid, v in vehicles.items():
    if v["cls"] not in classes:
        err(f"{vid}: unknown class {v['cls']}")
    if v["theme"] not in themes:
        err(f"{vid}: unknown InteriorTheme {v['theme']}")

for cid in re.findall(r'Cosmetic", Id = "([^"]+)"', read("TuningConfig")):
    if cid not in cosmetics:
        err(f"TuningConfig mastery reward: unknown cosmetic {cid}")
dp = read("DriverPassConfig")
for cid in re.findall(r'cos\("([^"]+)"\)', dp):
    if cid not in cosmetics:
        err(f"DriverPassConfig: unknown cosmetic {cid}")
for vid in re.findall(r'Kind = "Car", Id = "([^"]+)"', dp):
    if vid not in vehicles or not vehicles[vid]["robux"]:
        err(f"DriverPassConfig: car {vid} missing or not a RobuxOnly event car")
lo = read("LiveOpsConfig")
for cid in re.findall(r'Cosmetic = "([^"]+)"', lo):
    if cid not in cosmetics and cid != "random_solid_paint_unowned":
        err(f"LiveOpsConfig: unknown cosmetic {cid}")
for group in re.findall(r'Cosmetics = \{([^}]*)\}', lo):
    for cid in re.findall(r'"([^"]+)"', group):
        if cid not in cosmetics:
            err(f"LiveOpsConfig leaderboard reward: unknown cosmetic {cid}")
for vid in re.findall(r'Car = \{ Id = "([^"]+)"', lo):
    if vid not in vehicles or not vehicles[vid]["robux"]:
        err(f"LiveOpsConfig event car {vid} missing or not RobuxOnly")
for cid in re.findall(r'Grant = \{ Cosmetic = "([^"]+)" \}', mon_src):
    if cid not in cosmetics:
        err(f"MonetizationConfig grant: unknown cosmetic {cid}")
for k in pass_keys_in_cos:
    if k not in passes:
        err(f"CosmeticsConfig PassKey {k} is not a game pass")
for k in product_keys_in_cos:
    if k not in products:
        err(f"CosmeticsConfig ProductKey {k} is not a product")
for cid in ["title_legend", "sign_ascendant"]:  # granted in ProgressService
    if cid not in cosmetics:
        err(f"ProgressService grants unknown cosmetic {cid}")

# Rank class unlocks agree with VehicleConfig.Classes
unlocks = {}
for block in re.split(r'\n\n\t\{ Id = ', rank_src):
    rid = re.match(r'(\d+), Name', block) or re.search(r'\{ Id = (\d+), Name', block)
    cls = re.search(r'UnlocksClass = "(\w+)"', block)
    if rid and cls:
        unlocks[cls.group(1)] = int(rid.group(1))
for c, r in classes.items():
    if unlocks.get(c) != r:
        err(f"class {c}: VehicleConfig unlock rank {r} but RankConfig unlocks it at {unlocks.get(c)}")

# Prices and EXP agree with tools/pacing.py
spec = importlib.util.spec_from_file_location("pacing", os.path.join(ROOT, "tools", "pacing.py"))
pacing = importlib.util.module_from_spec(spec)
with contextlib.redirect_stdout(io.StringIO()):
    spec.loader.exec_module(pacing)
for c, (ur, prices) in pacing.CLASSES.items():
    cfg = sorted(v["price"] for v in vehicles.values() if v["cls"] == c and not v["robux"])
    if cfg != sorted(prices):
        err(f"class {c}: VehicleConfig prices {cfg} != pacing.py {sorted(prices)}")
    if classes.get(c) != ur:
        err(f"class {c}: unlock rank {classes.get(c)} != pacing.py {ur}")
exp_cfg = [int(x) for x in re.findall(r'ExpToNext = (\d+), Tiers', rank_src)]
exp_model = [pacing.nice(pacing.HOURS[i] * pacing.exp_per_hr(i + 1)) for i in range(9)] + [0]
if exp_cfg != exp_model:
    err(f"RankConfig ExpToNext {exp_cfg} != pacing.py {exp_model}")
pay_cfg = [float(x) for x in re.findall(r'PayoutMultiplier = ([\d.]+)', rank_src)]
if pay_cfg != pacing.PAYOUT:
    err(f"RankConfig PayoutMultiplier {pay_cfg} != pacing.py {pacing.PAYOUT}")
cash_cfg = [int(x) for x in re.findall(r'RankUpCash = (\d+)', rank_src)]
if cash_cfg != pacing.RANKUP_CASH:
    err(f"RankConfig RankUpCash {cash_cfg} != pacing.py {pacing.RANKUP_CASH}")

# credits and model ids must match the game (both files are generated)
for tool in ("make_credits.py", "upload_models.py"):
    r = subprocess.run([sys.executable, os.path.join(os.path.dirname(os.path.abspath(__file__)), tool), "--check"],
                       capture_output=True, text=True)
    if r.returncode != 0:
        err(f"{tool} --check: {(r.stdout + r.stderr).strip()}")

print(f"vehicles {len(vehicles)}, cosmetics {len(cosmetics)}, passes {len(passes)}, products {len(products)}")
if errors:
    print("PROBLEMS:")
    for e in errors:
        print("  -", e)
    sys.exit(1)
print("config OK")
