#!/usr/bin/env python3
"""Synthesise the city's ambience: sound/petopia/*.wav.

    python3 tools/sound/make_sounds.py                      writes sound/petopia/
    python3 tools/sound/make_sounds.py --check              regenerates twice and compares the
                                                            two with each other and with the
                                                            shipped files; checks the loops' seams
    python3 tools/sound/make_sounds.py --spectrograms DIR   a PNG of each file, to look at

Nothing here is sampled or lifted from anywhere: every file is computed, so the
result is original work under the repository's own licence (see
sound/petopia/LICENSE.md). The noise is seeded, so a second run writes
byte-identical files. The filters are the ones of the BMX addon's
tools/sound/make_sounds.py.

THE LOOPS repeat without a seam: everything in them is made CIRCULARLY (the
noise is filtered in the frequency domain, the swells are whole numbers of
cycles, and a grain that runs past the end goes on at the start). Their lengths
differ (10, 9 and 7 s), so the three together take over ten minutes to repeat.
  wind_trees  a west wind in half-bare trees: a low rush, and over it the hiss
              of the leaves still up there, which swells after the rush does
  traffic     streets a few blocks off: tyres and engines with the highs gone,
              and a car now and then that is a little nearer than the rest
  leaves      dry leaves blown over concrete: hundreds of tiny scrapes, thick
              and thin, over a little air

THE CALLS are one-shots, each with a short, dull echo off the buildings:
  bird1  a two-note whistle, the second lower (a chickadee's autumn song)
  bird2  a run of quick falling chips (a sparrow)
  bird3  a few slurred warbles (a robin)
  crow1  two caws        crow2  three, quicker

22050 Hz: nothing in them is above 9 kHz, and half the rate is half the memory.
"""
import argparse
import hashlib
import io
import math
import os
import sys
import wave

import numpy as np

RATE = 22050
HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, "..", "..", "sound", "petopia")


def wav_bytes(x, level):
    """`level` is the peak, linear."""
    x = np.asarray(x, dtype=np.float64)
    x = x / np.max(np.abs(x)) * level
    pcm = np.round(x * 32767).astype("<i2")
    buf = io.BytesIO()
    with wave.open(buf, "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(RATE)
        w.writeframes(pcm.tobytes())
    return buf.getvalue()


# ------------------------------------------------------------------------- filters

def circular(x, shape):
    """Filter a loop in the frequency domain, so it stays seamless. `shape(f)` is
    the gain at each frequency."""
    X = np.fft.rfft(x)
    f = np.fft.rfftfreq(len(x), 1 / RATE)
    y = np.fft.irfft(X * shape(f), len(x))
    return y / np.sqrt(np.mean(y * y))


def band(lo, hi, slope=2):
    """A band pass with soft skirts: flat from lo to hi, `slope` poles either side."""
    def shape(f):
        f = np.maximum(f, 1e-3)
        return 1 / np.sqrt((1 + (lo / f) ** (2 * slope)) * (1 + (f / hi) ** (2 * slope)))
    return shape


def swell(n, parts):
    """A slow curve that fits the loop: [(whole cycles, depth, phase)], about 1."""
    t = np.arange(n) / n
    y = np.ones(n)
    for cycles, depth, phase in parts:
        y += depth * np.sin(2 * math.pi * (cycles * t + phase))
    return np.maximum(y, 0.05)


# --------------------------------------------------------------------------- loops

def wind_trees():
    rng = np.random.default_rng(7001)
    n = 10 * RATE
    rush = circular(rng.standard_normal(n), band(140, 420, 1))
    body = circular(rng.standard_normal(n), band(350, 1100, 1))
    hiss = circular(rng.standard_normal(n), band(2200, 5200, 2))
    # the crowns answer the wind a moment late: the same swell, shifted
    parts = [(1, 0.30, 0.0), (2, 0.18, 0.31), (3, 0.12, 0.72)]
    late = [(c, d * 1.5, p - c * 0.05) for c, d, p in parts]
    flutter = 1 + 0.25 * circular(rng.standard_normal(n), band(2, 9, 2))
    return rush * swell(n, parts) + 0.55 * body * swell(n, parts) \
        + 0.30 * hiss * swell(n, late) * np.maximum(flutter, 0.2)


def traffic():
    rng = np.random.default_rng(7002)
    n = 9 * RATE
    # the hum of everything at once: buildings take the highs out
    y = circular(rng.standard_normal(n), band(55, 170, 1)) * swell(n, [(1, 0.12, 0.2), (2, 0.08, 0.6)])
    y += 0.30 * circular(rng.standard_normal(n), band(250, 700, 2))
    # single cars: a swell of tyre noise each, going round the loop's end
    t = np.arange(n) / RATE
    dur = n / RATE
    for at, width, lo, hi, amp in ((1.4, 0.75, 220, 620, 0.55), (4.3, 1.0, 160, 480, 0.75), (7.2, 0.6, 300, 850, 0.38)):
        d = (t - at + dur / 2) % dur - dur / 2
        y += amp * np.exp(-0.5 * (d / width) ** 2) * circular(rng.standard_normal(n), band(lo, hi, 2))
    return y


def leaves():
    rng = np.random.default_rng(7003)
    n = 7 * RATE
    y = np.zeros(n)
    thick = swell(n, [(1, 0.35, 0.1), (3, 0.3, 0.4), (5, 0.25, 0.8)])
    thick = thick / np.max(thick)
    placed = 0
    while placed < 1500:
        at = int(rng.integers(n))
        if rng.random() > thick[at]:
            continue
        # one leaf's edge catching the concrete: a few ms of noise with a pitch to it
        m = int(rng.uniform(0.002, 0.014) * RATE)
        k = np.arange(m)
        f = rng.uniform(1800, 6500)
        g = rng.standard_normal(m) * 0.6 + np.sin(2 * math.pi * f * k / RATE + rng.uniform(0, 6.28))
        g *= np.sin(math.pi * (k + 0.5) / m) ** 2 * np.exp(-3.0 * k / m)
        y[(at + k) % n] += g * rng.uniform(0.15, 1.0) ** 2
        placed += 1
    y = circular(y, band(1300, 6500, 2))
    air = circular(rng.standard_normal(n), band(900, 4200, 1))
    # the odd grain stands far over the rest: rounded off, so the file is not all headroom
    return np.tanh(0.6 * y) + 0.22 * air * thick


# --------------------------------------------------------------------------- calls

def outdoors(x, seed, wet):
    """The street's answer: a tail of duller and duller echoes off the buildings,
    and the ends taken down to nothing."""
    rng = np.random.default_rng(seed)
    m = int(0.55 * RATE)
    t = np.arange(m) / RATE
    ir = rng.standard_normal(m) * np.exp(-t / 0.11) * np.minimum(1, t / 0.03)
    n = len(x) + m
    size = 1 << (n - 1).bit_length()
    f = np.fft.rfftfreq(size, 1 / RATE)
    tail = np.fft.irfft(np.fft.rfft(x, size) * np.fft.rfft(ir, size) * band(500, 3200, 1)(f), size)[:n]
    y = np.concatenate([x, np.zeros(m)])
    y = y / np.max(np.abs(y)) + wet * tail / np.max(np.abs(tail))
    k = int(0.004 * RATE)
    y[:k] *= np.linspace(0, 1, k)
    k = int(0.12 * RATE)
    y[-k:] *= np.linspace(1, 0, k) ** 2
    return y


def whistle(freqs, dur, attack=0.03, release=0.06, second=0.06):
    """One slurred note through `freqs`, evenly spaced over `dur` seconds."""
    n = int(dur * RATE)
    t = np.arange(n) / RATE
    f = np.interp(t, np.linspace(0, dur, len(freqs)), freqs)
    ph = 2 * math.pi * np.cumsum(f) / RATE
    env = np.minimum(1, t / attack) * np.minimum(1, (dur - t) / release)
    return (np.sin(ph) + second * np.sin(2 * ph)) * np.sin(env * math.pi / 2) ** 2


def lay(notes):
    """[(start in seconds, samples)] on one track, with a little quiet before it."""
    end = max(int(at * RATE) + len(x) for at, x in notes)
    y = np.zeros(end)
    for at, x in notes:
        o = int(at * RATE)
        y[o:o + len(x)] += x
    return y


def bird1():
    a = whistle([3950, 3930, 3900], 0.36)
    b = whistle([3380, 3370, 3330], 0.40) * 0.85
    return outdoors(lay([(0, a), (0.44, b)]), 7101, 0.22)


def bird2():
    rng = np.random.default_rng(7102)
    notes, at = [], 0.0
    for i in range(6):
        top = 5400 + rng.uniform(-150, 150)
        notes.append((at, whistle([top, 4300, 3500], 0.055, 0.006, 0.03) * (0.6 + 0.08 * i)))
        at += 0.105 - 0.004 * i
    return outdoors(lay(notes), 7102, 0.2)


def bird3():
    notes = [(0.00, whistle([2150, 2750, 2300], 0.17, 0.02, 0.04)),
             (0.21, whistle([2850, 2250, 2600], 0.16, 0.02, 0.04) * 0.9),
             (0.50, whistle([2050, 2500, 3000], 0.15, 0.02, 0.04)),
             (0.69, whistle([2700, 2350, 2100], 0.21, 0.02, 0.06) * 0.85)]
    return outdoors(lay(notes), 7103, 0.25)


def caw(rng, dur, base):
    """A crow: a buzzing voice whose pitch jumps up and sags, through a throat
    with two resonances, and rough, because the voice breaks up as it goes."""
    n = int(dur * RATE)
    t = np.arange(n) / RATE
    wobble = np.interp(t, np.linspace(0, dur, 14), rng.normal(0, 0.012, 14))
    f0 = base * (np.interp(t / dur, [0, 0.12, 0.55, 1], [0.86, 1.06, 1.0, 0.80]) + wobble)
    ph = 2 * math.pi * np.cumsum(f0) / RATE
    y = np.zeros(n)
    k = 1
    while k * base * 1.1 < 7500:
        f = k * base
        throat = math.exp(-((f - 1350) / 480) ** 2) + 0.55 * math.exp(-((f - 2500) / 700) ** 2) + 0.05
        y += throat * np.sin(k * ph + rng.uniform(0, 6.28))
        k += 1
    rough = 1 + 0.55 * np.sin(ph / 2 + 0.7) * np.minimum(1, t / (0.5 * dur))
    noise = rng.standard_normal(n)
    X = np.fft.rfft(noise) * band(1000, 2800, 2)(np.fft.rfftfreq(n, 1 / RATE))
    noise = np.fft.irfft(X, n)
    y = y / np.max(np.abs(y)) * rough + 0.35 * noise / np.max(np.abs(noise))
    env = np.minimum(1, t / 0.018) * np.minimum(1, (dur - t) / (0.35 * dur))
    return y * np.sin(env * math.pi / 2)


def crow1():
    rng = np.random.default_rng(7201)
    return outdoors(lay([(0, caw(rng, 0.34, 455)), (0.52, caw(rng, 0.38, 440) * 0.9)]), 7201, 0.35)


def crow2():
    rng = np.random.default_rng(7202)
    return outdoors(lay([(0, caw(rng, 0.23, 500)), (0.33, caw(rng, 0.23, 495) * 0.95),
                         (0.66, caw(rng, 0.27, 480) * 0.85)]), 7202, 0.35)


# name, maker, loop, peak. The loops sit lower: they play under everything else.
SOUNDS = [
    ("wind_trees", wind_trees, True, 0.7),
    ("traffic", traffic, True, 0.7),
    ("leaves", leaves, True, 0.7),
    ("bird1", bird1, False, 0.8),
    ("bird2", bird2, False, 0.8),
    ("bird3", bird3, False, 0.8),
    ("crow1", crow1, False, 0.8),
    ("crow2", crow2, False, 0.8),
]


def samples(data):
    with wave.open(io.BytesIO(data)) as w:
        return np.frombuffer(w.readframes(w.getnframes()), "<i2").astype(np.float64) / 32767


def seam(x):
    """The step over the loop's end against the ordinary steps in the file, and the
    loudness of its last 50 ms against its first: (step ratio, level ratio)."""
    steps = np.abs(np.diff(x))
    k = RATE // 20
    return abs(x[0] - x[-1]) / np.percentile(steps, 99.9), \
        math.sqrt(np.mean(x[:k] ** 2) / np.mean(x[-k:] ** 2))


def check():
    bad = 0
    for name, make, loop, level in SOUNDS:
        a, b = wav_bytes(make(), level), wav_bytes(make(), level)
        path = os.path.join(OUT, name + ".wav")
        shipped = open(path, "rb").read() if os.path.exists(path) else b""
        says = ["two runs alike" if a == b else "TWO RUNS DIFFER",
                "as shipped" if a == shipped else "NOT THE SHIPPED FILE"]
        ok = a == b == shipped
        x = samples(a)
        if loop:
            step, lev = seam(x)
            good = step <= 1.0 and 0.5 < lev < 2.0
            ok = ok and good
            says.append(f"seam step {step:.2f} of a big one, level {lev:.2f}" + ("" if good else " BAD SEAM"))
        rms = 20 * math.log10(math.sqrt(np.mean(x * x)))
        print(f"{'ok  ' if ok else 'FAIL'} {name:11s} {len(x) / RATE:5.2f}s rms {rms:6.1f} dB  "
              f"{hashlib.sha1(a).hexdigest()[:12]}  {', '.join(says)}")
        bad += not ok
    return 1 if bad else 0


def spectrograms(folder):
    """Time across, 0 to 11 kHz up, 80 dB from black to white. A loop is shown
    twice over, so a seam would stand in the middle of the picture."""
    from PIL import Image
    os.makedirs(folder, exist_ok=True)
    for name, _, loop, _ in SOUNDS:
        with open(os.path.join(OUT, name + ".wav"), "rb") as f:
            x = samples(f.read())
        if loop:
            x = np.concatenate([x, x])
        size = 512
        hop = max(1, (len(x) - size) // 900)
        win = np.hanning(size)
        cols = [np.abs(np.fft.rfft(x[i:i + size] * win)) for i in range(0, len(x) - size, hop)]
        db = 20 * np.log10(np.array(cols).T[::-1] + 1e-9)
        v = np.clip((db - db.max() + 80) / 80, 0, 1)
        Image.fromarray((v * 255).astype(np.uint8)).save(os.path.join(folder, name + ".png"))


def main():
    ap = argparse.ArgumentParser(description="the city's ambience, synthesised")
    ap.add_argument("--check", action="store_true")
    ap.add_argument("--spectrograms", metavar="DIR")
    args = ap.parse_args()
    if args.check:
        return check()
    if args.spectrograms:
        return spectrograms(args.spectrograms)
    os.makedirs(OUT, exist_ok=True)
    total = 0
    for name, make, _, level in SOUNDS:
        data = wav_bytes(make(), level)
        with open(os.path.join(OUT, name + ".wav"), "wb") as f:
            f.write(data)
        total += len(data)
        print(f"wrote sound/petopia/{name}.wav  {len(data)} bytes")
    print(f"{total / 1e6:.2f} MB in all")
    return 0


if __name__ == "__main__":
    sys.exit(main())
