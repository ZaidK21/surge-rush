# Generates the police siren (Config/PoliceConfig Siren). Uploaded as asset 116534314214986.
# Run: python3 tools/make_siren.py, then convert siren.wav to .ogg for upload.
# Original two-tone "wail" siren, 4 s loop, seamless (whole number of cycles per loop).
import numpy as np, wave
SR, T = 44100, 4.0
FMIN, FMAX = 650.0, 1450.0
t = np.arange(int(SR * T)) / SR
fmid, amp = (FMIN + FMAX) / 2, (FMAX - FMIN) / 2
assert abs(fmid * T - round(fmid * T)) < 1e-9  # loop joins without a click
# f(t) = fmid - amp*cos(2*pi*t/T); phase = integral
phase = 2 * np.pi * (fmid * t - amp * T / (2 * np.pi) * np.sin(2 * np.pi * t / T))
x = np.sin(phase) + 0.35 * np.sin(3 * phase) + 0.15 * np.sin(5 * phase)  # horn-like odd harmonics
x = np.tanh(1.6 * x)  # a little speaker drive
x *= 0.6 / np.max(np.abs(x))
with wave.open("siren.wav", "wb") as w:
    w.setnchannels(1); w.setsampwidth(2); w.setframerate(SR)
    w.writeframes((x * 32767).astype("<i2").tobytes())
print("ok", len(x) / SR, "s")
