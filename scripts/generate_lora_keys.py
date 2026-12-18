"""Synthesize Lora Keys and Lora Felt from resonant impulses and filtered noise. No samples required."""
import math
import random
import struct
import wave
from pathlib import Path

RATE = 48000
OUT = Path(__file__).resolve().parents[1] / "Sources/LoraVoice/Resources/Sounds"


def impact(track, rng, ms, pitch, gain, softness):
    """A keycap hitting its seat. Each mode rings for a different time."""
    start = round(ms * RATE / 1000)
    modes = [(342, .40, 19), (728, .37, 11), (1253, .23, 13),
             (2180, .29, 6), (3340, .16, 4), (5410, .13, 3)]
    for frequency, strength, decay in modes:
        omega = math.tau * frequency * pitch * rng.uniform(.973, 1.027) / RATE
        phase = rng.uniform(-.8, .8)
        for i in range(min(len(track) - start, int(decay * RATE * .007))):
            t = i * 1000 / RATE
            envelope = (1 - math.exp(-t / .34)) * math.exp(-t / decay)
            track[start+i] += gain * strength * envelope * math.sin(omega*i + phase)
    # Brief textured contact with a softer tail from the switch housing.
    fast = slow = 0
    for i in range(min(len(track) - start, RATE // 20)):
        t = i * 1000 / RATE
        fast += (rng.uniform(-1, 1) - fast) * softness
        slow += (fast - slow) * .12
        envelope = (1 - math.exp(-t / .15)) * (math.exp(-t / 3) + .32 * math.exp(-t / 10))
        track[start+i] += gain * (fast - slow) * envelope * 1.9


def chime(track, ms, hz, gain, decay):
    start = round(ms * RATE / 1000)
    for i in range(len(track) - start):
        t = i / RATE
        phase = math.tau * hz * t
        env = (1 - math.exp(-t * 380)) * math.exp(-t * 1000 / decay)
        track[start+i] += gain * env * (math.sin(phase) + .18 * math.sin(phase * 2.013))


def render(name, duration, peak, hits, tones=()):
    rng = random.Random("Lora Keys/" + name)
    track = [0.] * round(RATE * duration)
    for hit in hits:
        impact(track, rng, *hit)
    for tone in tones:
        chime(track, *tone)
    write_wave(f"lora-keys-{name}", track, peak)


def write_wave(name, track, peak):
    scale = peak * 32767 / max(map(abs, track))
    samples = [round(x * scale * min(1, (len(track)-1-i) / 480)) for i, x in enumerate(track)]
    with wave.open(str(OUT / f"{name}.wav"), "wb") as f:
        f.setparams((1, 2, RATE, 0, "NONE", "not compressed"))
        f.writeframes(struct.pack(f"<{len(samples)}h", *samples))


def felt(name, duration, peak, notes):
    """A padded key striking a small wooden resonator, with a muted rebound."""
    rng = random.Random("Lora Felt/" + name)
    track = [0.] * round(RATE * duration)
    for ms, hz, gain, decay in notes:
        impact(track, rng, ms, hz / 510, .45 * gain, .24)
        impact(track, rng, ms + 12, hz / 680, .14 * gain, .16)
        start = round(ms * RATE / 1000)
        for i in range(len(track) - start):
            t = i / RATE
            # The brief downward pitch bend gives the key a soft, hollow knock.
            phase = math.tau * hz * (t + .0007 * (1 - math.exp(-t * 230)))
            body = math.sin(phase) + .35 * math.sin(phase * 2.67) * math.exp(-t * 96)
            track[start+i] += gain * body * (1 - math.exp(-t * 950)) * math.exp(-t * 1000 / decay)
    # Roll off the highest frequencies as a felt damper would.
    for _ in range(2):
        previous = 0.
        for i, sample in enumerate(track):
            previous += .35 * (sample - previous)
            track[i] = previous
    write_wave(f"lora-felt-{name}", track, peak)


if __name__ == "__main__":
    # Travel, bottom-out and rebound. The upstroke has a lighter, higher seat.
    render("start", .155, .73, [(1, 1.41, .32, .66), (9, .91, 1, .50), (15, .82, .23, .34)])
    render("stop", .135, .65, [(1, 1.12, .23, .49), (6, 1.70, 1, .85), (10, 1.46, .25, .61)])
    render("cancel", .31, .49, [(1, .93, .75, .43), (59, .68, 1, .35)],
           [(60, 196, .23, 44)])
    render("done", .27, .36, [(1, 1.53, .32, .41)],
           [(2, 784, .22, 29), (44, 1174.66, .24, 37)])
    render("error", .38, .36, [(1, .80, .42, .48), (114, .68, .35, .39)],
           [(2, 369.99, .24, 40), (115, 277.18, .29, 47)])

    # Felt uses a rising press, a single lower release and a soft double knock to cancel.
    felt("start", .175, .43, [(1, 330, .56, 11), (24, 494, 1, 20)])
    felt("stop", .145, .39, [(1, 294, 1, 18)])
    felt("cancel", .235, .33, [(1, 262, 1, 15), (76, 220, .78, 18)])
    felt("done", .280, .26, [(1, 494, .85, 24), (67, 740, 1, 32)])
    felt("error", .325, .31, [(1, 311, 1, 25), (112, 233, .95, 30)])
