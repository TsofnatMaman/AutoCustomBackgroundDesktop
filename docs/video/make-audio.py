#!/usr/bin/env python3
"""Synthesizes the soundtrack for tech-showcase.mp4 (original, no samples): an ambient pad,
a soft arpeggio, a gentle pulse in the countdown scene, a tick + tock on every calendar flip,
faint key clicks while the config is typed, and a small chime when the countdown ends.
Usage: python3 docs/video/make-audio.py out.wav [tech|iq]     (needs numpy)
Timings mirror the timelines in tech-showcase.html ("tech") and iq-showcase.html ("iq")."""
import sys, wave
import numpy as np

PROFILES = {
  'tech': dict(dur=27.0, starts=[13.8 + i * .55 for i in range(12)], fl=.5, pulse=(12.7, 21.5), keys=(.65, 3.1), term=(4.6, 5.1, 5.6),
               blips=((7.5, 76), (8.6, 79), (9.2, 1100), (10.1, 880), (10.8, 1318)), steps=(11.45, 11.85, 12.25, 12.65), done=13.0,
               hit=13.8 + 11 * .55 + .5, pops=()),
  'iq':   dict(dur=32.0, starts=[15.0 + .75 * i for i in range(7)] + [20.9] + [22.0 + .6 * i for i in range(7)], fl=.55, pulse=(14.8, 27.0), keys=(3.7, 5.8), term=(),
               blips=((7.6, 76), (8.6, 79), (10.1, 1100), (11.0, 880), (11.7, 1318), (21.0, 83)), steps=(12.35, 12.75, 13.15, 13.55), done=14.0,
               hit=None, pops=tuple(.6 + .18 * i for i in range(12))),
}
PR = PROFILES[sys.argv[2] if len(sys.argv) > 2 else 'tech']
SR, DUR = 44100, PR['dur']
N = int(SR * DUR)
rng = np.random.default_rng(7)
L = np.zeros(N); R = np.zeros(N)

def add(buf, sig, t0, gain=1.0):
    i = int(t0 * SR)
    if i >= N: return
    sig = sig[: N - i]
    buf[i:i + len(sig)] += sig * gain

def both(sig, t0, gain=1.0, pan=0.0):
    add(L, sig, t0, gain * (1 - max(pan, 0))); add(R, sig, t0, gain * (1 + min(pan, 0)))

def mid(f): return 440.0 * 2 ** ((f - 69) / 12)
def tvec(d): return np.arange(int(d * SR)) / SR

# ---------- music: Am - F - C - G, 5 s per chord ----------
CH = [([57, 60, 64, 67], 45), ([53, 57, 60, 64], 41), ([48, 52, 55, 59], 36), ([55, 59, 62, 66], 43)]
BEAT = 60 / 96
t = 0.0; k = 0
while t < DUR:
    notes, root = CH[k % 4]; d = 5.0 + 1.6
    tv = tvec(d)
    env = np.minimum(tv / 1.4, 1) * np.minimum((d - tv) / 1.6, 1)
    pad = np.zeros_like(tv)
    for n in notes:
        for det in (-.12, .0, .12):
            f = mid(n) * 2 ** (det / 12)
            pad += (np.sin(2 * np.pi * f * tv) + .35 * np.sin(4 * np.pi * f * tv) + .12 * np.sin(6 * np.pi * f * tv)) / 3
    pad *= env * .055
    both(pad, t, 1, pan=0)
    bass = np.sin(2 * np.pi * mid(root) * tv) * env * .16
    both(bass, t, 1)
    t += 5.0; k += 1

# arpeggio (plucks) with a ping-pong echo
EIGHTH = BEAT / 2
pat = [0, 2, 1, 3, 2, 1, 3, 2]
step = 0; t = 2.0
while t < DUR - 1.5:
    notes, _ = CH[int(t // 5) % 4]
    n = notes[pat[step % 8]] + 12
    tv = tvec(.7); f = mid(n)
    pl = (np.sin(2 * np.pi * f * tv) + .4 * np.sin(4 * np.pi * f * tv) * np.exp(-tv * 14)) * np.exp(-tv * 7)
    amp = .075 * min(1, (t - 2.0) / 3.0) * min(1, (DUR - 1.2 - t) / 1.5)
    add(L, pl, t, amp); add(R, pl, t + .02, amp * .8)
    add(R, pl, t + EIGHTH * 1.5, amp * .45); add(L, pl, t + EIGHTH * 3, amp * .25)
    t += EIGHTH; step += 1

# pulse during the countdown scene: soft kick on every beat, hat on the off-beat
def kick():
    tv = tvec(.35); f = 120 * np.exp(-tv * 22) + 42
    return np.sin(2 * np.pi * np.cumsum(f) / SR) * np.exp(-tv * 11)
def hat():
    tv = tvec(.06); x = rng.standard_normal(len(tv)); x = x - np.concatenate(([0], x[:-1]))  # crude high-pass
    return x * np.exp(-tv * 70)
t = PR['pulse'][0]
while t < PR['pulse'][1]:
    both(kick(), t, .22); both(hat(), t + BEAT / 2, .05, pan=.3); t += BEAT

# ---------- UI sounds ----------
def tick(freq=2100, d=.05):
    tv = tvec(d); click = rng.standard_normal(len(tv)) * np.exp(-tv * 400)
    return click * .5 + np.sin(2 * np.pi * freq * tv) * np.exp(-tv * 110)
def tock(freq=620, d=.11):
    tv = tvec(d); return np.sin(2 * np.pi * freq * tv * (1 - .15 * tv / d)) * np.exp(-tv * 40) + .3 * rng.standard_normal(len(tv)) * np.exp(-tv * 250)

STARTS = PR['starts']; FL = PR['fl']
for i, s in enumerate(STARTS):
    both(tick(2100 + i * 25), s + .02, .55)               # page lifts
    both(tock(640 - i * 8), s + FL * .86, .5)             # page lands
# faint key clicks while config.json is typed (0.6 - 3.1 s)
t = PR['keys'][0]
while t < PR['keys'][1]:
    both(tick(1500 + rng.integers(0, 600), .03), t, .09, pan=rng.uniform(-.2, .2)); t += rng.uniform(.035, .09)
# terminal lines
for s in PR['term']:
    t = s
    while t < s + .42: both(tick(1700 + rng.integers(0, 500), .03), t, .08); t += rng.uniform(.03, .05)
# job finished chimes (Actions), installer toggles + button
def blip(f, d=.25):
    tv = tvec(d); return np.sin(2 * np.pi * f * tv) * np.exp(-tv * 14) * (1 - np.exp(-tv * 400))
for tt, f in PR['blips']:
    both(blip(f if f > 200 else mid(f)), tt, .12)   # jobs done, field focus, checkbox, button, ...
for tt in PR['steps']: both(blip(mid(84), .15), tt, .05)   # installer steps
both(blip(mid(88), .6), PR['done'], .1)                    # installed
for tt in PR['pops']: both(blip(1760, .12), tt, .045, pan=.2)   # pictures appear

# the big day: low hit + sparkle
T0 = PR['hit']
if T0:
    tv = tvec(1.6); both(np.sin(2 * np.pi * 55 * tv * (1 - .2 * tv)) * np.exp(-tv * 3.2), T0, .5)
    for j, n in enumerate((72, 76, 79, 84, 88, 91)):
        tv = tvec(1.4); f = mid(n)
        both((np.sin(2 * np.pi * f * tv) + .3 * np.sin(6 * np.pi * f * tv)) * np.exp(-tv * 3.4), T0 + .06 * j, .1, pan=(j - 2.5) / 6)
else:  # end card: one soft sparkle
    for j, n in enumerate((79, 84, 88, 91)):
        tv = tvec(1.4); f = mid(n)
        both((np.sin(2 * np.pi * f * tv) + .3 * np.sin(6 * np.pi * f * tv)) * np.exp(-tv * 3.4), 26.9 + .09 * j, .07, pan=(j - 1.5) / 5)

# ---------- master ----------
fade = np.minimum(np.arange(N) / (SR * .8), 1) * np.minimum((N - np.arange(N)) / (SR * 2.0), 1)
L *= fade; R *= fade
# light bus compression via soft clip, then peak normalize to -2 dBFS
L, R = np.tanh(L * 1.3), np.tanh(R * 1.3)
peak = max(np.abs(L).max(), np.abs(R).max()); g = 10 ** (-2 / 20) / peak
pcm = (np.stack([L, R], 1) * g * 32767).astype('<i2')
with wave.open(sys.argv[1] if len(sys.argv) > 1 else 'soundtrack.wav', 'wb') as w:
    w.setnchannels(2); w.setsampwidth(2); w.setframerate(SR); w.writeframes(pcm.tobytes())
