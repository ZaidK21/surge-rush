"""
Surface library for the cockpits (cockpit_bake.py): tileable maps per surface kind, written to
assets_src/pbr/_lib/<kind>_{var,height,rough}.png (+ _albedo.png for kinds that keep their own colour).

    python3 cockpit_textures.py

var: brightness variation around 1.0 (x 0.5 in the file), multiplied by the surface's own colour at bake time, so one
leather grain serves black, cream and red leather alike. height: from the photo set's normal map (integrated: the high
model has no UVs for a tangent-space normal map, so the bake uses a bump from this height). Sources: Poly Haven (CC0,
assets_src/pbr/<name>/LICENCE.json); carbon weave and brushed metal are drawn here.
"""
import os

import numpy as np
from PIL import Image

ROOT = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", ".."))
PBR = os.path.join(ROOT, "assets_src", "pbr")
LIB = os.path.join(PBR, "_lib")
N = 1024


def load(name, key):
    im = Image.open(os.path.join(PBR, name, key + ".jpg")).convert("RGB").resize((N, N), Image.LANCZOS)
    return np.asarray(im, np.float64) / 255


def height_from_normal(nrm):
    """Poisson-integrate an OpenGL normal map (x right, y up) into a 0..1 height field (FFT, tiles seamlessly)."""
    n = nrm * 2 - 1
    nz = np.clip(n[..., 2], 0.2, 1)
    gx, gy = -n[..., 0] / nz, n[..., 1] / nz          # image rows run down: y flips
    ky, kx = np.meshgrid(np.fft.fftfreq(N), np.fft.fftfreq(N), indexing="ij")
    k2 = kx ** 2 + ky ** 2
    k2[0, 0] = 1
    h = np.real(np.fft.ifft2((np.fft.fft2(gx) * -1j * kx + np.fft.fft2(gy) * -1j * ky) / (2 * np.pi * k2)))
    h = highpass(h, 40)                                 # a bump map wants the grain, not the photo's swells
    h -= h.min()
    return h / max(h.max(), 1e-9)


def save(arr, kind, key):
    a = np.clip(arr, 0, 1)
    mode = "L" if a.ndim == 2 else "RGB"
    Image.fromarray((a * 255 + 0.5).astype(np.uint8), mode).save(os.path.join(LIB, f"{kind}_{key}.png"))


def highpass(a, cycles):
    """Keep detail finer than 1/cycles of the tile: a photo's slow light falloff and stains, tiled, read as
    blotches on a dashboard."""
    ky, kx = np.meshgrid(np.fft.fftfreq(a.shape[0]), np.fft.fftfreq(a.shape[1]), indexing="ij")
    return np.real(np.fft.ifft2(np.fft.fft2(a) * (1 - np.exp(-(kx ** 2 + ky ** 2) * (a.shape[0] / cycles) ** 2))))


def variation(rgb, amount=1.0):
    lum = rgb @ np.array([0.2126, 0.7152, 0.0722])
    v = 1 + highpass(lum / lum.mean() - 1, 24) * amount
    return np.clip(v * 0.5, 0, 1)


def photo(kind, name, amount, rough, spread, keep_colour=False):
    """rough: the surface's mean roughness; spread: how far the photo's own roughness may wander from it (a wide
    spread reads as wet or greasy patches under a sky's reflection)."""
    alb = load(name, "diffuse")
    save(variation(alb, amount), kind, "var")
    if keep_colour:
        save(alb, kind, "albedo")
    save(height_from_normal(load(name, "nor_gl")), kind, "height")
    r = load(name, "rough")[..., 0]
    save(rough + spread * (r - r.mean()) / (r.std() + 1e-9), kind, "rough")


def smooth_noise(shape, scale, rng):
    """Value noise blurred by FFT: a soft random field, tileable."""
    f = np.fft.fft2(rng.standard_normal(shape))
    ky, kx = np.meshgrid(np.fft.fftfreq(shape[0]) * shape[0], np.fft.fftfreq(shape[1]) * shape[1], indexing="ij")
    r = np.real(np.fft.ifft2(f * np.exp(-(kx ** 2 / scale[1] ** 2 + ky ** 2 / scale[0] ** 2))))
    return (r - r.mean()) / (r.std() + 1e-9)


def carbon():
    """2x2 twill: tows 1/32 of the tile wide, each a rounded ridge whose fibres run along it; warp and weft
    alternate in the stepped diagonal of a twill. The sheen difference between the two directions is what reads
    as carbon, so it goes into the colour (variation) and the roughness."""
    tows = 32
    y, x = np.mgrid[0:N, 0:N] / N * tows
    ix, iy = np.floor(x).astype(int), np.floor(y).astype(int)
    warp = ((ix + iy) // 2) % 2 == 0                  # 2 over, 2 under, shifted one tow per row: twill
    fx, fy = x - ix, y - iy
    across = np.where(warp, fx, fy)                    # position across the tow
    along = np.where(warp, fy, fx)
    ridge = np.sin(np.pi * across) ** 0.6
    rng = np.random.default_rng(7)
    fibre = smooth_noise((N, N), (N / 2, N / 40), rng)
    fibre_t = smooth_noise((N, N), (N / 40, N / 2), rng)
    fib = np.where(warp, fibre, fibre_t)
    h = ridge * (0.85 + 0.15 * np.sin(np.pi * along)) + 0.04 * fib
    sheen = np.where(warp, 1.25, 0.75) * (0.75 + 0.25 * ridge) + 0.05 * fib
    save(np.clip(sheen * 0.5, 0, 1), "carbon", "var")
    save(h / h.max(), "carbon", "height")
    save(np.where(warp, 0.22, 0.32) + 0.05 * (1 - ridge), "carbon", "rough")


def brushed():
    """Brushed aluminium: fine lines along x, a slow cloudy sheen across them."""
    rng = np.random.default_rng(11)
    lines = smooth_noise((N, N), (N / 1.2, N / 300), rng)
    cloud = smooth_noise((N, N), (N / 60, N / 60), rng)
    save(np.clip((1 + 0.04 * lines + 0.015 * cloud) * 0.5, 0, 1), "brushed", "var")
    h = lines - lines.min()
    save(h / h.max(), "brushed", "height")
    save(np.clip(0.30 + 0.03 * lines + 0.015 * cloud, 0, 1), "brushed", "rough")


def grain():
    """Moulded dash plastic: the fine pebble of leather_white, flatter, matte."""
    save(variation(load("leather_white", "diffuse"), 0.3), "grain", "var")
    save(height_from_normal(load("leather_white", "nor_gl")), "grain", "height")
    save(np.full((N, N), 0.62) + 0.06 * (load("leather_white", "rough")[..., 0] - 0.5), "grain", "rough")


def main():
    os.makedirs(LIB, exist_ok=True)
    photo("leather", "brown_leather", 0.55, 0.55, 0.05)
    photo("leather_fine", "leather_white", 0.5, 0.48, 0.04)
    photo("alcantara", "velour_velvet", 0.35, 0.9, 0.03)
    photo("carpet", "dirty_carpet", 0.55, 0.92, 0.03)
    photo("cloth", "poly_wool_herringbone", 0.6, 0.86, 0.03)
    photo("wood", "rosewood_veneer1", 1.0, 0.22, 0.03, keep_colour=True)
    carbon()
    brushed()
    grain()
    # self-check: the integrated height of a known bump reproduces its slope direction
    t = np.zeros((N, N, 3))
    yy, xx = np.mgrid[0:N, 0:N] / N
    h0 = np.sin(2 * np.pi * 40 * xx)
    t[..., 0] = (-np.gradient(h0, axis=1) * N / 400 + 1) / 2
    t[..., 1] = 0.5
    t[..., 2] = 1
    h1 = height_from_normal(t)
    assert np.corrcoef(h0.ravel(), h1.ravel())[0, 1] > 0.99, "height integration flipped"
    print("written", sorted(os.listdir(LIB)))


if __name__ == "__main__":
    main()
