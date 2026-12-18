# Generates the city's background sounds (Config/AmbienceConfig), original work:
#   city.wav  30 s loop: distant traffic rumble, cars passing far off, a few birds
#   waves.wav 12 s loop: surf on the beach (played from the shore, fades with distance)
# Run: venv/bin/python -I tools/make_ambience.py OUTDIR, convert to .ogg and upload as Audio.
# Every layer is built round the loop (circular FFT filtering, events wrapped at the end), so
# each file loops with no click or seam.
import sys, wave
import numpy as np

SR = 44100
rng = np.random.default_rng(7)


def shaped_noise(n, shape):
    """Noise whose spectrum is shape(f), periodic over n samples."""
    spec = np.fft.rfft(rng.standard_normal(n))
    f = np.fft.rfftfreq(n, 1 / SR)
    x = np.fft.irfft(spec * shape(f), n)
    return x / np.max(np.abs(x))


def wrap_add(out, start, clip):
    idx = (start + np.arange(len(clip))) % len(out)
    np.add.at(out, idx, clip)


def save(path, x):
    x = x / np.max(np.abs(x)) * 0.7
    with wave.open(path, "wb") as w:
        w.setnchannels(1); w.setsampwidth(2); w.setframerate(SR)
        w.writeframes((x * 32767).astype("<i2").tobytes())
    print(path, len(x) / SR, "s")


def city(n):
    t = np.arange(n) / SR
    # far traffic: brown-ish rumble with a gentle 2-band roll-off, slowly breathing
    rumble = shaped_noise(n, lambda f: 1 / (1 + (f / 120) ** 2) + 0.15 / (1 + (f / 900) ** 2))
    rumble *= 1 + 0.25 * np.sin(2 * np.pi * t * 2 / (n / SR))  # 2 swells per loop: whole cycles
    out = 0.55 * rumble
    # cars passing far off: band-limited whooshes, 1.5-3 s, rise and fall
    hiss = shaped_noise(n, lambda f: np.exp(-((f - 700) / 500) ** 2))
    for _ in range(9):
        length = int(SR * rng.uniform(1.5, 3.0))
        start = int(rng.uniform(0, n))
        env = np.sin(np.linspace(0, np.pi, length)) ** 2 * rng.uniform(0.12, 0.25)
        wrap_add(out, start, np.roll(hiss, -start)[:length] * env)
    # birds: short rising chirps in little runs
    for _ in range(7):
        start = rng.uniform(0, n / SR)
        base = rng.uniform(2600, 3800)
        for k in range(rng.integers(2, 5)):
            length = int(SR * rng.uniform(0.06, 0.11))
            tt = np.arange(length) / SR
            sweep = base * (1 + 0.35 * tt / tt[-1])
            chirp = np.sin(2 * np.pi * np.cumsum(sweep) / SR) * np.sin(np.linspace(0, np.pi, length)) * 0.05
            wrap_add(out, int((start + k * 0.16) * SR), chirp)
    return out


def waves(n):
    t = np.arange(n) / SR
    surf = shaped_noise(n, lambda f: 1 / (1 + (f / 500) ** 2) + 0.3 * np.exp(-((f - 2500) / 2000) ** 2))
    swell = np.zeros(n)
    for c in (0.15, 0.48, 0.8):  # three waves a loop, each a slow rise and a long wash out
        ph = (t / (n / SR) - c) % 1.0
        swell += np.where(ph < 0.12, (ph / 0.12) ** 2, np.exp(-(ph - 0.12) * 9))
    return surf * (0.15 + swell)


if __name__ == "__main__":
    out = sys.argv[1] if len(sys.argv) > 1 else "."
    a, b = city(SR * 30), waves(SR * 12)
    assert np.isfinite(a).all() and np.isfinite(b).all()
    save(f"{out}/city.wav", a)
    save(f"{out}/waves.wav", b)
