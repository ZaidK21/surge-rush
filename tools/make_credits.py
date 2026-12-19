# Writes CREDITS.md and src/ReplicatedStorage/Config/CreditsConfig.lua (the in-game Credits screen)
# from what the game actually uses, so neither can drift from the game:
#   * cars: every ModelName in VehicleConfig, PoliceConfig.Body and TrafficConfig.Bodies that has a
#     converted model (its 'credit' in blender/scripts/cars.json, copied from the download's LICENCE.json)
#   * city: every model in blender/scripts/city.json (the converted City Pack models), with the
#     licence the owner checked (tools/city_licences.json: listed = CC BY 3.0, the rest of a pack =
#     CC0). A model is credited under its Poly Pizza name: `credit_name`, else its file name.
# Only CC BY models need a credit; CC0 models are listed in CREDITS.md as thanks.
#   python3 tools/make_credits.py           write both files
#   python3 tools/make_credits.py --check   exit 1 if either file is out of date
import json, os, re, sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CFG = os.path.join(ROOT, "src", "ReplicatedStorage", "Config")
MD = os.path.join(ROOT, "CREDITS.md")
LUA = os.path.join(CFG, "CreditsConfig.lua")
CAR_LICENCES = {"CC Attribution": "CC BY 4.0"}
# what we changed (ModelLibrary.MakeBody strips the interior of traffic and police bodies)
CHANGES = {"player car": "repainted, debadged, new interior", "traffic car": "repainted, debadged, interior removed",
           "police car": "repainted, debadged, light bar added, interior removed"}


def read(path):
    with open(path, encoding="utf-8") as f:
        return f.read()


def used_car_stems():
    stems = re.findall(r'ModelName = "(\w+)"', read(os.path.join(CFG, "VehicleConfig.lua")))
    stems += re.findall(r'Body = "(\w+)"', read(os.path.join(CFG, "PoliceConfig.lua")))
    m = re.search(r"Bodies = \{([^}]*)\}", read(os.path.join(CFG, "TrafficConfig.lua")))
    stems += re.findall(r'"(\w+)"', m.group(1)) if m else []
    return list(dict.fromkeys(stems))


def car_credits():
    cars = json.loads(read(os.path.join(ROOT, "blender", "scripts", "cars.json")))
    by_stem = {v["stem"]: v for v in cars.values() if isinstance(v, dict) and "stem" in v}
    out, missing = [], []
    for stem in used_car_stems():
        spec = by_stem.get(stem)
        if not spec:
            missing.append(stem)  # no converted model yet: the game shows a placeholder, nothing to credit
            continue
        lic = spec.get("credit")  # copied from the download's LICENCE.json when the car was added
        if not lic:
            sys.exit(f"{stem}: cars.json has no 'credit' (name, author, licence, url from its LICENCE.json)")
        name = CAR_LICENCES.get(lic["licence"])
        if not name:
            sys.exit(f"{stem}: licence '{lic['licence']}' is not one the game may use")
        role = {"police": "police car", "traffic": "traffic car"}.get(spec.get("class"), "player car")
        author = lic["author"] + (f", based on a model by {lic['based_on']}" if lic.get("based_on") else "")
        out.append({"model": lic["name"], "author": author, "licence": name, "url": lic.get("url", ""),
                    "changes": CHANGES[role], "use": role, "stem": stem})
    return out, missing


def city_credits():
    lic = json.loads(read(os.path.join(ROOT, "tools", "city_licences.json")))["packs"]
    cfg = json.loads(read(os.path.join(ROOT, "blender", "scripts", "city.json")))
    by, cc0 = [], []
    for name, m in sorted(cfg["models"].items()):
        kit = cfg["kits"][m["kit"]]
        pack = lic[kit["pack"]]
        model = m.get("credit_name", m["file"])
        author = next((a for a, models in pack["cc_by"].items() if model in models), None)
        entry = {"model": model, "pack": f'{pack["title"]}, {m["kit"]}', "changes": m.get("changes", "restyled colours"),
                 "use": "city"}
        if author:
            by.append({**entry, "author": author, "licence": "CC BY 3.0", "url": m.get("url", "")})
        else:
            cc0.append({**entry, "author": m.get("author", pack["title"].split(" by ")[-1])})
    # downloaded textured models (blender/scripts/convert_textured.py, listed in textured.json)
    textured = json.loads(read(os.path.join(ROOT, "blender", "scripts", "textured.json")))["models"]
    for spec in textured.values():
        c = spec["credit"]
        name = CAR_LICENCES.get(c["licence"])
        if not name:
            sys.exit(f"{c['name']}: licence '{c['licence']}' is not one the game may use")
        by.append({"model": c["name"], "author": c["author"], "licence": name, "url": c["url"],
                   "pack": "Sketchfab", "changes": "rescaled, split for the game", "use": "city"})
    # one credit per model, even if the city uses it under several names
    seen, uniq = set(), []
    for c in by:
        key = (c["model"], c["author"], c["pack"])
        if key not in seen:
            seen.add(key)
            uniq.append(c)
    cc0_seen = {(c["model"], c["author"], c["pack"]) for c in cc0}
    # textured nature props (blender/scripts/convert_textured.py): kit file names from its NATURE table
    nature = read(os.path.join(ROOT, "blender", "scripts", "convert_textured.py"))
    for kit_file in re.findall(r'"\w+": \("(\w+)", \d+\)', nature):
        cc0_seen.add((kit_file, "Quaternius", "Stylized Nature MegaKit by Quaternius"))
    cc0_seen = sorted(cc0_seen)
    return uniq, cc0_seen, lic


def line(c):
    return f'"{c["model"]}" by {c["author"]}, {c["licence"]}, modified ({c["changes"]})'


def render(cars, city, cc0, lic, missing):
    md = ["# Credits", "",
          "Surge Rush uses these models under Creative Commons licences. **Generated by `tools/make_credits.py`; do not edit",
          "by hand.** Run it after adding or dropping a model (a car in `VehicleConfig`, `PoliceConfig.Body` or",
          "`TrafficConfig.Bodies`, a city model in `blender/scripts/city.json`); it rewrites this file and the in-game Credits",
          "screen (`src/ReplicatedStorage/Config/CreditsConfig.lua`) together. `--check` fails if either is out of date.",
          "", "## In the game: CC BY models (shown on the Credits screen)", "", "### Cars", ""]
    md += [f"- {line(c)}. {c['use'].capitalize()}." + (f" <{c['url']}>" if c["url"] else "") for c in cars] or ["- none"]
    md += ["", "### City", ""]
    md += [f"- {line(c)}. From {c['pack']}." + (f" <{c['url']}>" if c.get("url") else "") for c in city] or ["- none yet"]
    md += ["", "Real car names are trademarks of their makers. In the game every car is debadged and renamed; the credits",
           "name the model files only.", "", "## In the game: CC0 models (no credit needed, thank you)", ""]
    md += [f"- \"{m}\" ({p})" for m, a, p in cc0] or ["- none yet"]
    md += ["", "First-person cockpits (next update): cut from the credited cars above; their surfaces use Poly Haven",
           "textures (CC0, polyhaven.com) and the gauge lettering is drawn with the Inter typeface (SIL Open Font",
           "Licence 1.1; only rendered into images, the font itself is not shipped)."]
    if missing:
        md += ["", "Not credited because the game has no converted model for them yet (it shows a placeholder): "
               + ", ".join(missing) + "."]
    md += ["", "## Reference: City Pack licences (checked by the owner, 2026-12-17)", "",
           "Source: `tools/city_licences.json`. Everything not listed here is CC0. A CC BY model needs a credit only once",
           "the game uses it: model name, author, the licence and a note that it was changed.", ""]
    for key, pack in lic.items():
        md.append(f"**{pack['title']}**: " + ("all CC0." if not pack["cc_by"] else "CC BY 3.0:"))
        for author, models in pack["cc_by"].items():
            md.append(f"- {author}: " + ", ".join(models))
        md.append("")
    lua = ["--!strict", "-- CreditsConfig (ModuleScript) — ReplicatedStorage/Config/CreditsConfig",
           "-- GENERATED by tools/make_credits.py from the models the game uses. Do not edit by hand.",
           "-- The Credits screen (UI/Menu/Credits) shows every line.", "", "return {", "\tCars = {"]
    lua += [f"\t\t{json.dumps(line(c), ensure_ascii=False)}," for c in cars]
    lua += ["\t},", "\tCity = {"]
    lua += [f"\t\t{json.dumps(line(c), ensure_ascii=False)}," for c in city]
    lua += ["\t},", "}"]
    return "\n".join(md).rstrip() + "\n", "\n".join(lua) + "\n"


def main(argv):
    cars, missing = car_credits()
    city, cc0, lic = city_credits()
    md, lua = render(cars, city, cc0, lic, missing)
    if argv[:1] == ["--check"]:
        stale = [p for p, text in ((MD, md), (LUA, lua)) if not os.path.exists(p) or read(p) != text]
        print("credits up to date" if not stale else "out of date (run tools/make_credits.py): " + ", ".join(stale))
        return 1 if stale else 0
    for p, text in ((MD, md), (LUA, lua)):
        with open(p + ".tmp", "w", encoding="utf-8") as f:
            f.write(text)
        os.replace(p + ".tmp", p)
    print(f"{len(cars)} car credits, {len(city)} city credits, {len(cc0)} CC0 city models; no model yet: {missing}")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
