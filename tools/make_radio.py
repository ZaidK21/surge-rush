# Generates the Car Radio stations (Config/RadioConfig), original work: three seamless loops.
#   surge_fm.wav     synthwave, 108 BPM, A minor
#   neon_lofi.wav    lo-fi beats, 82 BPM (swung), F major 7ths
#   coast_drive.wav  funk-house, 122 BPM, D dorian
# Run: venv/bin/python -I tools/make_radio.py OUTDIR, convert to .ogg and upload as Audio.
# Everything is rendered into one circular buffer (notes and the reverb tail wrap round),
# so each file loops with no click or seam.
import os, sys
import numpy as np
from scipy.signal import butter, sosfilt

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from make_ambience import SR, wrap_add, save  # noqa: E402

rng = np.random.default_rng(11)


def hz(m):
    return 440.0 * 2 ** ((m - 69) / 12)


def env(n, a=0.005, d=0.1, s=0.6, r=0.08):
    """ADSR over n samples (release inside n)."""
    t = np.arange(n) / SR
    e = np.where(t < a, t / max(a, 1e-6), s + (1 - s) * np.exp(-(t - a) / max(d, 1e-6)))
    rs = int(r * SR)
    if 0 < rs < n:
        e[-rs:] *= np.linspace(1, 0, rs)
    return e


def osc(m, n, kind="saw", detune=0.0):
    t = np.arange(n) / SR
    f = hz(m) * (1 + detune)
    if kind == "sine":
        return np.sin(2 * np.pi * f * t)
    if kind == "tri":
        return 2 / np.pi * np.arcsin(np.sin(2 * np.pi * f * t))
    top = max(1, min(40, int(SR / 2 / f)))  # band-limited: no aliasing hiss
    k = np.arange(1, top + 1)[:, None]
    if kind == "square":
        k = k[::2]
    return (np.sin(2 * np.pi * f * k * t) / k).sum(0) * (0.6 if kind == "saw" else 0.8)


def low(m):
    """Fold a bass note into E1..D#2 (41-78 Hz): lower than that phone speakers and earbuds drop."""
    return 40 + (m - 40) % 12


def lp(x, cutoff, order=2):
    return sosfilt(butter(order, min(cutoff, SR * 0.45), "low", fs=SR, output="sos"), x)


def hp(x, cutoff, order=2):
    return sosfilt(butter(order, cutoff, "high", fs=SR, output="sos"), x)


def circ_reverb(x, seconds=1.6, mix=0.18, tone=4000):
    n = len(x)
    ir_n = int(seconds * SR)
    ir = rng.standard_normal(ir_n) * np.exp(-np.arange(ir_n) / SR * 6.9 / seconds)
    ir = lp(ir, tone)
    ir /= np.sqrt(np.sum(ir ** 2))
    pad = np.zeros(n)
    pad[:ir_n] = ir
    wet = np.fft.irfft(np.fft.rfft(x) * np.fft.rfft(pad), n)  # circular: the tail wraps to the start
    return x + mix * wet


# --- drums -------------------------------------------------------------------------------------
def kick(punch=1.0):
    n = int(0.35 * SR)
    t = np.arange(n) / SR
    f = 48 + 110 * np.exp(-t * 28)
    return np.sin(2 * np.pi * np.cumsum(f) / SR) * np.exp(-t * 9) * punch


def snare(tone=190, snap=1.0):
    n = int(0.22 * SR)
    t = np.arange(n) / SR
    noise = hp(rng.standard_normal(n), 1500) * np.exp(-t * 18) * 0.5 * snap
    return noise + np.sin(2 * np.pi * tone * t) * np.exp(-t * 30) * 0.5


def clap():
    n = int(0.2 * SR)
    t = np.arange(n) / SR
    burst = sum(np.roll(np.exp(-t * 60), int(k * 0.011 * SR)) for k in range(3))
    return lp(hp(rng.standard_normal(n), 900), 5000) * burst * 0.4


def hat(open_=False):
    n = int((0.25 if open_ else 0.05) * SR)
    t = np.arange(n) / SR
    return hp(rng.standard_normal(n), 7000) * np.exp(-t * (12 if open_ else 70)) * 0.25


class Track:
    def __init__(self, bpm, bars, swing=0.0):
        self.bpm, self.bars, self.swing = bpm, bars, swing
        self.beat = 60 / bpm
        self.n = int(round(bars * 4 * self.beat * SR))
        self.buses = {}

    def at(self, bar, beat):
        """Sample index of a beat (fractional) in a bar; 8th-note swing pushes the off-beats late."""
        whole, frac = divmod(beat, 1)
        if abs(frac - 0.5) < 1e-6:
            frac += self.swing * 0.5
        return int(round(((bar * 4) + whole + frac) * self.beat * SR))

    def add(self, bus, bar, beat, clip, gain=1.0):
        b = self.buses.setdefault(bus, np.zeros(self.n))
        wrap_add(b, self.at(bar, beat) % self.n, clip * gain)

    def note(self, bus, bar, beat, m, beats, kind="saw", gain=0.3, cut=3000, adsr=(0.005, 0.15, 0.6, 0.06), unison=0.0):
        n = int(beats * self.beat * SR)
        x = osc(m, n, kind)
        if unison:
            x = (x + osc(m, n, kind, unison) + osc(m, n, kind, -unison)) / 2.2
        x = lp(x, cut) * env(n, *adsr)
        self.add(bus, bar, beat, x, gain)

    def mix(self, levels, sidechain=None, verb=None):
        out = np.zeros(self.n)
        for name, x in self.buses.items():
            x = x * levels.get(name, 1.0)
            if sidechain and name in sidechain[1]:  # duck the pads under the kick: the "pump"
                out += x * sidechain[0]
            else:
                out += x
        if verb:
            out = circ_reverb(out, *verb)
        out = np.tanh(out / np.max(np.abs(out)) * 1.6)  # soft glue, not a brick wall
        return out


def duck_curve(tr, depth=0.55):
    """1 everywhere, dipping after each quarter note (kick)."""
    q = int(tr.beat * SR)
    t = np.arange(q) / SR
    one = 1 - depth * np.exp(-t * 9)
    return np.tile(one, tr.n // q + 1)[: tr.n]


def melody(tr, bus, sections, scale, chords, kind, gain, cut, octave, density, adsr, seed):
    """A motif per section (rhythm + scale steps), moved onto each bar's chord and varied lightly."""
    r = np.random.default_rng(seed)
    for (start, length) in sections:
        rhythm = []
        beat = 0.0
        while beat < 8:  # a 2-bar motif
            step = r.choice([0.5, 0.5, 1.0, 1.0, 1.5, 2.0]) if r.random() < density else 1.0
            if r.random() < density:
                rhythm.append((beat, min(step, 8 - beat)))
            beat += step
        steps = np.cumsum(r.choice([-2, -1, -1, 0, 1, 1, 2], len(rhythm)))
        for bar in range(start, start + length, 2):
            var = r.random() < 0.35  # some repeats change their last notes
            for k, (b, d) in enumerate(rhythm):
                root = chords[(bar + int(b // 4)) % len(chords)][0]
                deg = steps[k] + (r.integers(-1, 2) if var and k >= len(rhythm) - 2 else 0)
                idx = int(np.argmin([abs((s % 12) - (root % 12)) for s in scale]))
                i = idx + int(deg)
                m = scale[i % len(scale)] + 12 * (i // len(scale)) + octave
                tr.note(bus, bar + int(b // 4), b % 4, m, d * 0.95, kind, gain, cut, adsr)


def surge_fm():
    tr = Track(108, 40)
    # Am - F - C - G, B section F - G - Em - Am
    A = [(57, 60, 64), (53, 57, 60), (48, 52, 55), (55, 59, 62)]
    B = [(53, 57, 60), (55, 59, 62), (52, 55, 59), (57, 60, 64)]
    for bar in range(40):
        sec_b = 24 <= bar < 32
        ch = (B if sec_b else A)[bar % 4]
        for m in ch:
            tr.note("pad", bar, 0, m + 12, 4, "saw", 0.12, 1800 + 900 * (bar % 8) / 8, (0.25, 0.6, 0.7, 0.3), unison=0.006)
        for e in range(8):  # driving 8th bass, octave jump on the off-beat
            tr.note("bass", bar, e * 0.5, low(ch[0]) + (12 if e % 2 else 0), 0.45, "saw", 0.35, 900, (0.003, 0.12, 0.4, 0.03))
        if bar >= 4:
            for e in range(16):  # arp up and down the chord
                seq = [0, 1, 2, 1]
                tr.note("arp", bar, e * 0.25, ch[seq[e % 4]] + 24, 0.22, "square", 0.06, 3500, (0.002, 0.08, 0.2, 0.02))
        for q in range(4):
            tr.add("drums", bar, q, kick(), 0.9)
        if bar >= 2:
            for q in (1, 3):
                tr.add("drums", bar, q, snare(200), 0.6)
                tr.add("drums", bar, q, clap(), 0.6)
            for e in range(8):
                tr.add("drums", bar, e * 0.5 + 0.0, hat(e % 2 == 1), 0.6 if e % 2 else 0.35)
        if bar % 8 == 7:  # fill into each section
            for s in (3.0, 3.25, 3.5, 3.75):
                tr.add("drums", bar, s, snare(230), 0.45)
    scale = [57, 59, 60, 62, 64, 65, 67]  # A natural minor
    melody(tr, "lead", [(8, 8), (16, 8), (32, 8)], scale, A, "saw", 0.13, 2600, 12, 0.7, (0.01, 0.2, 0.55, 0.08), 3)
    melody(tr, "lead", [(24, 8)], scale, B, "square", 0.11, 2200, 12, 0.6, (0.01, 0.2, 0.55, 0.08), 4)
    duck = duck_curve(tr)
    return tr.mix({"pad": 1.5, "bass": 0.6, "arp": 1.6, "lead": 2.2, "drums": 0.7}, (duck, {"pad", "bass", "arp"}), (1.8, 0.22, 3500))


def neon_lofi():
    tr = Track(82, 28, swing=0.33)
    # Fmaj7 - Em7 - Dm7 - Cmaj7, B section Bbmaj7 - Am7 - Gm7 - C7
    A = [(53, 57, 60, 64), (52, 55, 59, 62), (50, 53, 57, 60), (48, 52, 55, 59)]
    B = [(46, 50, 53, 57), (45, 48, 52, 55), (43, 46, 50, 53), (48, 52, 55, 58)]
    for bar in range(28):
        ch = (B if 16 <= bar < 24 else A)[bar % 4]
        for k, m in enumerate(ch):  # soft keys, a little strum
            tr.note("keys", bar, 0 + k * 0.03, m + 12, 3.6, "tri", 0.11, 1600, (0.01, 0.8, 0.35, 0.3))
            tr.note("keys", bar, 2.5 + k * 0.03, m + 12, 1.4, "tri", 0.06, 1400, (0.01, 0.5, 0.3, 0.2))
        tr.note("bass", bar, 0, ch[0] - 12, 1.8, "sine", 0.5, 400, (0.01, 0.3, 0.6, 0.1))
        tr.note("bass", bar, 2.5, ch[2] - 12, 1.2, "sine", 0.4, 400, (0.01, 0.3, 0.6, 0.1))
        tr.add("drums", bar, 0, kick(0.9), 0.8)
        tr.add("drums", bar, 1.5 if bar % 2 else 2.5, kick(0.7), 0.6)
        for q in (1, 3):
            tr.add("drums", bar, q, snare(180, 0.6), 0.45)
        for e in range(8):
            tr.add("drums", bar, e * 0.5, hat(), 0.35 if e % 2 else 0.5)
    scale = [53, 55, 57, 60, 62]  # F major pentatonic
    melody(tr, "lead", [(4, 12), (24, 4)], scale, A, "sine", 0.16, 2000, 12, 0.55, (0.02, 0.3, 0.5, 0.15), 7)
    melody(tr, "lead", [(16, 8)], scale, B, "tri", 0.14, 1800, 12, 0.5, (0.02, 0.3, 0.5, 0.15), 8)
    out = tr.mix({"keys": 1.6, "bass": 0.6, "lead": 1.5, "drums": 0.9}, None, (2.2, 0.28, 2500))
    # tape feel: warm low-pass, gentle wobble is skipped (it would break the loop length), vinyl crackle
    out = lp(np.concatenate([out[-SR:], out]), 9000)[SR:]  # pre-roll so the filter has no start transient
    crackle = np.zeros(tr.n)
    idx = rng.integers(0, tr.n, tr.n // 900)
    crackle[idx] = rng.uniform(-1, 1, len(idx))
    out += hp(crackle, 2000) * 0.12 + hp(rng.standard_normal(tr.n), 3000) * 0.004
    return out


def coast_drive():
    tr = Track(122, 48)
    # Dm7 - G7 (dorian vamp), B section Bbmaj7 - C - Am7 - Dm7
    A = [(50, 53, 57, 60), (55, 59, 62, 65)]
    B = [(46, 50, 53, 57), (48, 52, 55, 60), (45, 48, 52, 55), (50, 53, 57, 60)]
    for bar in range(48):
        sec_b = 24 <= bar < 32 or 40 <= bar < 44
        ch = B[bar % 4] if sec_b else A[(bar // 2) % 2]
        for s in (0.5, 1.75, 2.5, 3.5):  # off-beat chord stabs
            for m in ch:
                tr.note("stab", bar, s, m + 12, 0.2, "saw", 0.07, 2400, (0.002, 0.08, 0.2, 0.03))
        line = [0, 0, 12, 0, 7, 0, 10, 12]  # syncopated funk bass
        for e, off in enumerate(line):
            if e in (2, 5) and bar % 2:
                continue
            tr.note("bass", bar, e * 0.5, low(ch[0]) + off, 0.4, "square", 0.3, 1200, (0.002, 0.1, 0.5, 0.03))
        if bar >= 2:
            for q in range(4):
                tr.add("drums", bar, q, kick(), 0.85)
        for q in (1, 3):
            tr.add("drums", bar, q, clap(), 0.7)
        for e in range(8):
            tr.add("drums", bar, e * 0.5, hat(e % 2 == 1), 0.55 if e % 2 else 0.25)
        if bar % 8 == 7:
            for s in (2.0, 2.5, 3.0, 3.25, 3.5, 3.75):
                tr.add("drums", bar, s, snare(210), 0.4)
    scale = [50, 52, 53, 55, 57, 59, 60]  # D dorian
    melody(tr, "lead", [(8, 8), (16, 8), (32, 8)], scale, [(50,), (55,)], "square", 0.1, 3000, 12, 0.75, (0.005, 0.15, 0.5, 0.05), 12)
    melody(tr, "lead", [(24, 8), (40, 8)], scale, B, "saw", 0.1, 2600, 12, 0.65, (0.005, 0.15, 0.5, 0.05), 13)
    duck = duck_curve(tr, 0.45)
    return tr.mix({"stab": 1.6, "bass": 0.6, "lead": 2.0, "drums": 0.7}, (duck, {"stab", "bass"}), (1.2, 0.15, 4500))


if __name__ == "__main__":
    outdir = sys.argv[1]
    for name, fn in (("surge_fm", surge_fm), ("neon_lofi", neon_lofi), ("coast_drive", coast_drive)):
        x = fn()
        assert np.all(np.isfinite(x))
        seam = abs(x[0] - x[-1])
        assert seam < 0.05, f"{name}: loop seam jump {seam:.3f}"
        save(os.path.join(outdir, name + ".wav"), x)
