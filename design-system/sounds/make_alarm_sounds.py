#!/usr/bin/env python3
"""Synthesize the med alarm's bundled sounds.

Every sound is arithmetic on sine waves, so the files are ours to ship and a
run reproduces them bit for bit. Writes one IMA4 `.caf` per sound into
`Piru/iOS/`, where the alarm finds it by file name (`MedAlarmSound.fileName`),
and with `--wav <folder>` the uncompressed takes for listening.

    python3 design-system/sounds/make_alarm_sounds.py
    python3 design-system/sounds/make_alarm_sounds.py --wav /tmp/alarm-sounds

An alarm sound loops for as long as the alarm rings, so each one is a phrase
that ends on its own tail and starts again without a click. iOS plays the
default sound in place of a file of 30 seconds or more.
"""

from __future__ import annotations

import argparse
import subprocess
import tempfile
import wave
from pathlib import Path

import numpy as np
from scipy.signal import fftconvolve

RATE = 44_100
PEAK = 0.84
REPO = Path(__file__).resolve().parents[2]
OUTPUT = REPO / "Piru" / "iOS"

NOTES = {"C": -9, "D": -7, "E": -5, "F": -4, "G": -2, "A": 0, "B": 2}


def hz(note: str) -> float:
    """Frequency of a note written like `E5` or `F#4`, A4 = 440 Hz."""
    name, octave = note[:-1], int(note[-1])
    semitone = NOTES[name[0]] + name.count("#") - name.count("b")
    return 440.0 * 2 ** ((semitone + 12 * (octave - 4)) / 12)


def partials(
    freq: float, seconds: float, voices: list[tuple[float, float, float]], attack: float
) -> np.ndarray:
    """A struck tone: each voice is (frequency ratio, level, decay seconds)."""
    t = np.arange(int(seconds * RATE)) / RATE
    tone = np.zeros_like(t)
    for ratio, level, decay in voices:
        tone += level * np.sin(2 * np.pi * freq * ratio * t) * np.exp(-t / decay)
    rise = np.minimum(t / attack, 1.0)
    return tone * rise * rise * (3 - 2 * rise)


def bell(freq: float, seconds: float = 2.6) -> np.ndarray:
    return partials(
        freq,
        seconds,
        [(1, 1.0, 0.9), (2.0, 0.35, 0.55), (3.01, 0.16, 0.35), (4.2, 0.07, 0.22)],
        attack=0.006,
    )


def mallet(freq: float, seconds: float = 1.4) -> np.ndarray:
    return partials(
        freq, seconds, [(1, 1.0, 0.32), (4.0, 0.22, 0.09), (9.2, 0.05, 0.03)], attack=0.004
    )


def ping(freq: float, seconds: float = 3.4) -> np.ndarray:
    return partials(
        freq, seconds, [(1, 1.0, 1.3), (2.76, 0.12, 0.5), (5.4, 0.04, 0.2)], attack=0.012
    )


def pluck(freq: float, seconds: float = 2.0) -> np.ndarray:
    return partials(
        freq,
        seconds,
        [(1, 1.0, 0.6), (2.0, 0.28, 0.3), (3.0, 0.1, 0.18), (5.9, 0.05, 0.08)],
        attack=0.005,
    )


def pad(notes: list[str], seconds: float) -> np.ndarray:
    """A held chord of slightly detuned sines that swells and falls away."""
    t = np.arange(int(seconds * RATE)) / RATE
    chord = np.zeros_like(t)
    for note in notes:
        for detune in (-0.0035, 0.0, 0.0035):
            chord += np.sin(2 * np.pi * hz(note) * (1 + detune) * t)
    swell = np.sin(np.pi * np.clip(t / seconds, 0, 1)) ** 1.5
    return chord / (3 * len(notes)) * swell


def place(track: np.ndarray, sound: np.ndarray, at: float, level: float = 1.0) -> None:
    start = int(at * RATE)
    end = min(start + len(sound), len(track))
    track[start:end] += level * sound[: end - start]


def room(dry: np.ndarray, seconds: float, wet: float, seed: int) -> np.ndarray:
    """A small room: the take convolved with decaying noise, mixed under it."""
    rng = np.random.default_rng(seed)
    n = int(seconds * RATE)
    impulse = rng.standard_normal(n) * np.exp(-np.arange(n) / (seconds * RATE / 5))
    tail = fftconvolve(dry, impulse)[: len(dry)]
    tail /= max(np.max(np.abs(tail)), 1e-9)
    return dry + wet * tail * np.max(np.abs(dry))


def finish(track: np.ndarray, fade_out: float = 0.4) -> np.ndarray:
    """Normalized, with both ends at silence so the loop point is quiet."""
    track = track / np.max(np.abs(track)) * PEAK
    n_in, n_out = int(0.004 * RATE), int(fade_out * RATE)
    track[:n_in] *= np.linspace(0, 1, n_in)
    track[-n_out:] *= np.linspace(1, 0, n_out) ** 2
    return track


def chime() -> np.ndarray:
    """Four bells rising, answered a little lower, then room to breathe."""
    track = np.zeros(int(9.0 * RATE))
    for index, note in enumerate(["C5", "E5", "G5", "C6"]):
        place(track, bell(hz(note)), 0.2 + 0.42 * index)
    for index, note in enumerate(["A5", "G5", "E5", "G5"]):
        place(track, bell(hz(note)), 3.4 + 0.42 * index, level=0.9)
    return finish(room(track, 1.6, 0.22, seed=11))


def marimba() -> np.ndarray:
    """A warm wooden figure in F that turns around twice."""
    track = np.zeros(int(8.0 * RATE))
    figure = [
        ("F4", 0.0),
        ("A4", 0.25),
        ("C5", 0.5),
        ("F5", 1.0),
        ("C5", 1.25),
        ("A4", 1.5),
        ("C5", 2.0),
        ("F5", 2.25),
    ]
    for bar, lift in enumerate([0.0, 3.2]):
        for note, beat in figure:
            place(
                track, mallet(hz(note)), 0.15 + lift + beat * 1.0, level=1.0 if bar == 0 else 0.92
            )
    place(track, mallet(hz("F3"), 2.0), 0.15, level=0.7)
    place(track, mallet(hz("C4"), 2.0), 3.35, level=0.7)
    return finish(room(track, 0.9, 0.14, seed=23))


def glass() -> np.ndarray:
    """Sparse high tones over a long tail."""
    track = np.zeros(int(10.0 * RATE))
    for note, at, level in [
        ("E6", 0.2, 1.0),
        ("B5", 1.5, 0.85),
        ("G#5", 2.7, 0.8),
        ("E6", 4.6, 0.95),
        ("C#6", 5.8, 0.85),
        ("B5", 6.9, 0.8),
    ]:
        place(track, ping(hz(note)), at, level)
    return finish(room(track, 2.4, 0.35, seed=37), fade_out=0.8)


def sunrise() -> np.ndarray:
    """A chord that swells in under plucked notes, louder each time around."""
    seconds = 12.0
    track = np.zeros(int(seconds * RATE))
    place(track, pad(["C4", "G4", "E5"], 6.0), 0.0, level=0.55)
    place(track, pad(["A3", "E4", "C5"], 6.0), 5.6, level=0.6)
    line = [
        "E5",
        "G5",
        "C6",
        "G5",
        "E5",
        "G5",
        "D6",
        "C6",
        "E5",
        "A5",
        "C6",
        "A5",
        "E5",
        "A5",
        "E6",
        "C6",
    ]
    for index, note in enumerate(line):
        at = 0.6 + index * 0.68
        place(track, pluck(hz(note)), at, level=0.35 + 0.65 * at / seconds)
    return finish(room(track, 1.8, 0.25, seed=41), fade_out=0.8)


SOUNDS = {
    "AlarmChime": chime,
    "AlarmMarimba": marimba,
    "AlarmGlass": glass,
    "AlarmSunrise": sunrise,
}


def write_wav(path: Path, track: np.ndarray) -> None:
    samples = np.round(track * 32767).astype("<i2")
    with wave.open(str(path), "wb") as out:
        out.setnchannels(1)
        out.setsampwidth(2)
        out.setframerate(RATE)
        out.writeframes(samples.tobytes())


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--wav", type=Path, help="also keep the uncompressed takes in this folder")
    args = parser.parse_args()

    with tempfile.TemporaryDirectory() as scratch:
        for name, make in SOUNDS.items():
            track = make()
            take = Path(args.wav or scratch) / f"{name}.wav"
            take.parent.mkdir(parents=True, exist_ok=True)
            write_wav(take, track)
            target = OUTPUT / f"{name}.caf"
            subprocess.run(
                ["afconvert", str(take), str(target), "-d", "ima4", "-f", "caff"], check=True
            )
            rms = float(np.sqrt(np.mean(track**2)))
            print(
                f"{target.relative_to(REPO)}  {len(track) / RATE:.1f} s  rms {rms:.3f}  {target.stat().st_size // 1024} KB"
            )


if __name__ == "__main__":
    main()
