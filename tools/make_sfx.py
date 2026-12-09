#!/usr/bin/env python3
"""Sound effects for the games, synthesised (no samples, no licences): games/sfx/<name>.wav
(22050 Hz mono 16 bit, small). Played by arcade.lua A.sound(name) with paplay / aplay.

    python3 tools/make_sfx.py
"""
import wave
from pathlib import Path

import numpy as np

OUT = Path(__file__).resolve().parents[1] / "games/sfx"
SR = 22050
rng = np.random.default_rng(7)


def t_(dur):
    return np.arange(int(SR * dur)) / SR


def env(n, a=0.01, r=0.1):
    """attack / release envelope over n samples"""
    e = np.ones(n)
    na, nr = max(1, int(a * SR)), max(1, int(r * SR))
    e[:na] = np.linspace(0, 1, na)
    e[-nr:] *= np.linspace(1, 0, nr)
    return e


def osc(freq, dur, kind="sine"):
    """an oscillator with a frequency that may change over time (array or number)"""
    n = int(SR * dur)
    f = np.broadcast_to(np.asarray(freq, dtype=float), (n,)) if np.ndim(freq) else np.full(n, float(freq))
    ph = 2 * np.pi * np.cumsum(f) / SR
    if kind == "saw":
        return 2 * ((ph / (2 * np.pi)) % 1) - 1
    if kind == "square":
        return np.sign(np.sin(ph))
    return np.sin(ph)


def noise(dur):
    return rng.uniform(-1, 1, int(SR * dur))


def lowpass(x, k):
    """a cheap one-pole low-pass, k 0..1 (small = darker)"""
    y = np.empty_like(x)
    acc = 0.0
    for i, v in enumerate(x):
        acc += k * (v - acc)
        y[i] = acc
    return y


def horn(dur, f1=392, f2=494):
    """a two-tone car horn: two buzzy notes together"""
    x = 0.5 * osc(f1, dur, "square") + 0.5 * osc(f2, dur, "square")
    return lowpass(x, 0.25) * env(len(x), 0.01, 0.04)


def mix(*parts):
    """parts: (start seconds, signal)"""
    n = max(int(s * SR) + len(x) for s, x in parts)
    out = np.zeros(n)
    for s, x in parts:
        i = int(s * SR)
        out[i:i + len(x)] += x
    return out


def sfx_boost():
    """speeding up: an engine revving up through two gears, and a whoosh"""
    d = 1.1
    t = t_(d)
    f = np.where(t < 0.5, 70 + 260 * (t / 0.5) ** 0.7, 120 + 330 * np.clip((t - 0.5) / 0.6, 0, 1) ** 0.7)
    eng = osc(f, d, "saw") * 0.55 + osc(f * 2.01, d, "saw") * 0.2
    eng = lowpass(eng, 0.35) * env(len(t), 0.02, 0.25)
    wh = lowpass(noise(d), 0.08) * np.linspace(0, 1.6, len(t)) * env(len(t), 0.3, 0.3)
    return eng + wh


def sfx_jam():
    """a traffic jam: brakes squeal, the engine dies down, and a few impatient horns"""
    sq = osc(2300 + 150 * np.sin(2 * np.pi * 9 * t_(0.45)), 0.45) * 0.25 * env(int(SR * 0.45), 0.01, 0.15)
    t = t_(0.9)
    eng = lowpass(osc(260 - 200 * (t / 0.9), 0.9, "saw"), 0.3) * 0.4 * env(len(t), 0.02, 0.3)
    return mix((0, sq), (0.05, eng), (0.55, horn(0.28)), (0.95, horn(0.18, 349, 440)), (1.2, horn(0.45)))


def sfx_crash():
    """a crash: a thump, crunching metal, a bit of glass"""
    d = 0.7
    t = t_(d)
    thump = osc(90 * np.exp(-t * 6), d) * np.exp(-t * 9)
    crunch = lowpass(noise(d), 0.45) * np.exp(-t * 5) * 0.8
    metal = (osc(523, d) + osc(1307, d) * 0.6 + osc(1910, d) * 0.4) * np.exp(-t * 7) * 0.18
    glass = np.zeros(len(t))
    for _ in range(14):
        i = int(rng.uniform(0.05, 0.45) * SR)
        n = int(0.03 * SR)
        glass[i:i + n] += osc(rng.uniform(3500, 6500), 0.03) * np.exp(-np.arange(n) / (0.006 * SR)) * 0.25
    return thump * 0.9 + crunch + metal + glass


def sfx_honk():
    """the red car: a short honk-honk"""
    return mix((0, horn(0.12, 440, 554)), (0.17, horn(0.2, 440, 554)))


def sfx_bonus():
    """bump bonus: a quick rising arpeggio"""
    parts = []
    for i, f in enumerate((523, 659, 784, 1047, 1319)):
        n = osc(f, 0.16, "square") * 0.35 + osc(f * 2, 0.16) * 0.15
        parts.append((i * 0.07, lowpass(n, 0.5) * env(len(n), 0.005, 0.1)))
    return mix(*parts)


def write(name, x):
    x = x / max(1e-9, np.max(np.abs(x))) * 0.85
    OUT.mkdir(parents=True, exist_ok=True)
    with wave.open(str(OUT / f"{name}.wav"), "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(SR)
        w.writeframes((x * 32767).astype("<i2").tobytes())
    print(f"{name}.wav  {len(x) / SR:.2f} s  {(OUT / f'{name}.wav').stat().st_size // 1024} kB")


if __name__ == "__main__":
    for name, fn in (("boost", sfx_boost), ("jam", sfx_jam), ("crash", sfx_crash), ("honk", sfx_honk),
                     ("bonus", sfx_bonus)):
        write(name, fn())
