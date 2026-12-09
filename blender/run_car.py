"""
Convert one car and make its review sheets, on any computer (Windows, macOS, Linux).

    python blender/run_car.py <cars.json key> [paint hex] [--render-only]

Run it with the pipeline's Python (the venv from SETUP in HANDOVER.md), from the project folder.
Writes to blender/exports/review/:
  <Stem>_convert.log   the full conversion log (send this when asking for help)
  <Stem>_review.png    12 views: 4 outside, 8 from the seats
  <Stem>_qa.png        outside hole check (any magenta = the cabin shows through the body)
and prints a short summary: the interior audit, every WARNING and the QA total.
"""
import json
import os
import subprocess
import sys

from PIL import Image, ImageDraw

HERE = os.path.dirname(os.path.abspath(__file__))
SCRIPTS = os.path.join(HERE, "scripts")
CARS = os.path.join(HERE, "exports", "cars")
OUT = os.path.join(HERE, "exports", "review")
VIEWS = "front34,rear34,side,front,cockpit,center,interior,rearright,bleft,bright,roof,dash".split(",")
QA_VIEWS = ["front34", "rear34", "left", "right", "top", "front", "rear", "high_left"]


def run(script, args, log=None, env=None):
    cmd = [sys.executable, os.path.join(SCRIPTS, script), "--"] + args
    e = dict(os.environ, **(env or {}))
    p = subprocess.run(cmd, cwd=SCRIPTS, env=e, capture_output=True, text=True, encoding="utf-8", errors="replace")
    text = p.stdout + p.stderr
    if log:
        with open(log, "w", encoding="utf-8") as fh:
            fh.write(text)
    if p.returncode != 0 and script != "qa_car.py":          # qa_car exits 1 when it finds holes
        print(text[-3000:])
        sys.exit(f"{script} failed (exit {p.returncode})")
    return text


def sheet(paths, labels, out, cols=2, max_w=1600):
    ims = [Image.open(p).convert("RGBA") for p in paths]
    w, h = ims[0].size
    rows = (len(ims) + cols - 1) // cols
    s = Image.new("RGB", (w * cols, h * rows), "white")
    d = ImageDraw.Draw(s)
    for i, (im, lab) in enumerate(zip(ims, labels)):
        bg = Image.new("RGBA", im.size, (255, 255, 255, 255))
        bg.alpha_composite(im)
        x, y = (i % cols) * w, (i // cols) * h
        s.paste(bg.convert("RGB"), (x, y))
        d.text((x + 12, y + 10), lab, fill="black")
    s.thumbnail((max_w, max_w * rows))
    s.save(out)


def main():
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    if not args:
        sys.exit(__doc__)
    key = args[0]
    paint = args[1] if len(args) > 1 else "#3E6FA8"
    with open(os.path.join(SCRIPTS, "cars.json")) as fh:
        stem = json.load(fh)[key]["stem"]
    os.makedirs(OUT, exist_ok=True)
    log = os.path.join(OUT, f"{stem}_convert.log")
    if "--render-only" not in sys.argv:
        print(f"converting {key} (a few minutes)...")
        run("convert_car.py", [key], log=log)
    print("rendering the review views...")
    prefix = os.path.join(OUT, stem)
    run("preview_car.py", [os.path.join(CARS, f"{stem}_preview.blend"), prefix, paint, ",".join(VIEWS), "ModernBrown"],
        env={"CC_PREVIEW_SAMPLES": os.environ.get("CC_PREVIEW_SAMPLES", "32")})
    sheet([f"{prefix}_{v}.png" for v in VIEWS], VIEWS, f"{prefix}_review.png")
    print("outside hole check...")
    qa = run("qa_car.py", [os.path.join(CARS, f"{stem}.blend"), prefix])
    sheet([f"{prefix}_qa_{v}.png" for v in QA_VIEWS], QA_VIEWS, f"{prefix}_qa.png", max_w=1280)

    print("\n==== SUMMARY", stem)
    if os.path.exists(log):
        with open(log, encoding="utf-8") as fh:
            for line in fh:
                if "INTERIOR_AUDIT" in line or "WARNING" in line or "Wheel_" in line and "->" in line:
                    print(line.rstrip())
    for line in qa.splitlines():
        if line.startswith("QA_TOTAL"):
            print(line)
    print(f"files: {prefix}_review.png, {prefix}_qa.png, {log}")


if __name__ == "__main__":
    main()
