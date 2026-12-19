# Generates the driving sounds (Config/CarSoundConfig), original work:
#   engine.wav 2 s loop: a 4-cylinder idle-to-cruise note. The game pitches it with PlaybackSpeed
#              (fake gears), so it is recorded low and dry.
#   squeal.wav 2 s loop: tyre squeal for drifts and hard cornering (volume follows the slide)
#   crash.wav  one-shot: a dull body thump with a short metal crunch
# Run: venv/bin/python -I tools/make_car_sounds.py OUTDIR, convert to .ogg and upload as Audio.
import os, sys
import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from make_ambience import SR, shaped_noise, wrap_add, save, rng  # noqa: E402

T = 2.0
N = int(SR * T)


def engine():
    # 4 cylinders at ~1800 rpm = 60 firings/s; 120 per loop, so the loop is seamless
    fire = 60.0
    assert abs(fire * T - round(fire * T)) < 1e-9
    out = np.zeros(N)
    pulse_len = int(SR / fire * 1.6)
    tt = np.arange(pulse_len) / SR
    body = np.exp(-tt * 55) * (np.sin(2 * np.pi * 95 * tt) + 0.5 * np.sin(2 * np.pi * 190 * tt + 0.7))
    grit = shaped_noise(N, lambda f: np.exp(-((f - 400) / 350) ** 2))
    for i in range(int(fire * T)):
        start = int(i * SR / fire)
        amp = 1.0 + 0.12 * rng.standard_normal() + (0.18 if i % 4 == 0 else 0)  # one cylinder a bit stronger: lope
        clip = body * amp + 0.35 * np.roll(grit, -start)[:pulse_len] * np.exp(-tt * 90)
        wrap_add(out, start, clip)
    rumble = shaped_noise(N, lambda f: 1 / (1 + (f / 70) ** 4))
    out += 0.25 * rumble
    return np.tanh(1.4 * out / np.max(np.abs(out)))  # exhaust drive


def squeal():
    t = np.arange(N) / SR
    # a wobbling tone (whole cycles of the wobble per loop) over a narrow hiss
    # f = 1150 + 90 sin(3 cycles) + 40 sin(11 cycles); its exact integral, periodic since 1150 * T is whole
    phase = 2 * np.pi * 1150 * t
    for a, m in ((90, 3), (40, 11)):
        phase -= a * T / m * np.cos(2 * np.pi * m * t / T)
    tone = np.sin(phase) + 0.3 * np.sin(2 * phase)
    hiss = shaped_noise(N, lambda fr: np.exp(-((fr - 1800) / 900) ** 2))
    return 0.6 * tone * (0.8 + 0.2 * np.sin(2 * np.pi * 7 * t / T)) + 0.5 * hiss


def crash():
    n = int(SR * 0.9)
    t = np.arange(n) / SR
    thump = np.sin(2 * np.pi * np.cumsum(55 + 70 * np.exp(-t * 18)) / SR) * np.exp(-t * 9)
    crunch = shaped_noise(n, lambda f: np.exp(-((f - 2600) / 1600) ** 2)) * np.exp(-t * 14)
    clang = sum(np.sin(2 * np.pi * fr * t) * np.exp(-t * d) for fr, d in ((410, 11), (1033, 16), (1771, 22), (2930, 30)))
    x = 1.0 * thump + 0.55 * crunch + 0.12 * clang
    x[: int(SR * 0.004)] *= np.linspace(0, 1, int(SR * 0.004))  # no click at the start
    return np.tanh(1.3 * x)


if __name__ == "__main__":
    out = sys.argv[1] if len(sys.argv) > 1 else "."
    e, s, c = engine(), squeal(), crash()
    for x in (e, s, c):
        assert np.isfinite(x).all()
    # loops must join: the step across the seam is no bigger than steps inside the loop
    for x in (e, s):
        assert abs(x[-1] - x[0]) <= np.max(np.abs(np.diff(x))), abs(x[-1] - x[0])
    save(f"{out}/engine.wav", e)
    save(f"{out}/squeal.wav", s)
    save(f"{out}/crash.wav", c)
