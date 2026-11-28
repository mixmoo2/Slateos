#!/usr/bin/env python3
"""Convert an audio file (MP3, MP4/M4A, WAV, ...) to a Slate / Note Block
Studio .nbt structure.

The result is a normal Minecraft structure file: a row of note blocks, one per
tick. Put it in a Slate music folder and the Jukebox will play it.

Requirements:
  * Python 3.8+
  * ffmpeg on PATH (only for compressed inputs; WAV is read with the stdlib)

Example:
  python3 tools/mp3-to-nbt.py song.mp3 song.nbt
  python3 tools/mp3-to-nbt.py clip.mp4 clip.nbt --max-seconds 45
"""

import argparse
import gzip
import math
import os
import shutil
import struct
import subprocess
import sys
import tempfile
import wave

SAMPLE_RATE = 22050
TPS = 10
FRAME = 2048
HOP = 512
MIN_HZ = 65.0
MAX_HZ = 1000.0


def read_audio(path):
    """Return (mono signed-16-bit samples, sample rate)."""
    if path.lower().endswith(".wav"):
        with wave.open(path, "rb") as handle:
            channels = handle.getnchannels()
            width = handle.getsampwidth()
            rate = handle.getframerate()
            data = handle.readframes(handle.getnframes())
        if width != 2:
            raise SystemExit("WAV input must be 16-bit PCM")
        if channels > 1:
            out = bytearray()
            for index in range(0, len(data), 2 * channels):
                total = 0
                for channel in range(channels):
                    total += struct.unpack_from("<h", data, index + 2 * channel)[0]
                out += struct.pack("<h", int(total / channels))
            data = bytes(out)
        if rate != SAMPLE_RATE:
            # Let ffmpeg resample if it is available; otherwise accept the
            # rate and adjust the frame timing below.
            if shutil.which("ffmpeg"):
                return decode_with_ffmpeg(path), SAMPLE_RATE
        return data, rate

    return decode_with_ffmpeg(path), SAMPLE_RATE


def decode_with_ffmpeg(path):
    ffmpeg = shutil.which("ffmpeg")
    if not ffmpeg:
        raise SystemExit(
            "ffmpeg is required for MP3/MP4 input. Install ffmpeg and put it on PATH."
        )
    command = [ffmpeg, "-v", "error", "-i", path, "-vn", "-ac", "1",
               "-ar", str(SAMPLE_RATE), "-f", "s16le", "-"]
    result = subprocess.run(command, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    if result.returncode != 0:
        raise SystemExit("ffmpeg could not read the audio:\n" +
                         result.stderr.decode("utf-8", "replace").strip())
    return result.stdout


def samples(data):
    count = len(data) // 2
    return struct.unpack("<" + "h" * count, data[:count * 2])


def detect_pitch(frame, rate):
    """Autocorrelation pitch estimate, or None for silence/unpitched frames."""
    count = len(frame)
    if count < 64:
        return None
    mean = sum(frame) / count
    values = [value - mean for value in frame]
    energy = sum(value * value for value in values)
    if energy < 1e6:
        return None

    min_lag = max(2, int(rate / MAX_HZ))
    max_lag = min(count // 2, int(rate / MIN_HZ))
    best_lag, best_score = None, 0.0
    for lag in range(min_lag, max_lag + 1):
        score = 0
        for index in range(0, count - lag):
            score += values[index] * values[index + lag]
        score /= (count - lag)
        if score > best_score:
            best_score, best_lag = score, lag
    # best_score is averaged per sample, while energy is the frame total.
    if best_lag is None or best_score < (energy / count) * 0.22:
        return None
    # Parabolic interpolation around the best lag.
    if min_lag < best_lag < max_lag:
        def corr(lag):
            total = 0
            for index in range(0, count - lag):
                total += values[index] * values[index + lag]
            return total / (count - lag)
        left, middle, right = corr(best_lag - 1), best_score, corr(best_lag + 1)
        denominator = left - 2 * middle + right
        if denominator != 0:
            best_lag += 0.5 * (left - right) / denominator
    return rate / best_lag


def pitch_to_key(frequency):
    if not frequency or frequency <= 0:
        return None
    midi = 69 + 12 * math.log(frequency / 440.0, 2)
    return max(0, min(87, int(round(midi)) - 24))


INSTRUMENTS = [
    "harp", "bass", "basedrum", "snare", "hat", "guitar", "flute", "bell",
    "chime", "xylophone", "iron_xylophone", "cow_bell", "didgeridoo", "bit",
    "banjo", "pling",
]


def choose_instrument(key):
    note = max(0, min(24, key - 33))
    if note < 6:
        return "bass"
    if note < 12:
        return "harp"
    if note < 18:
        return "guitar"
    return "flute"


def note_name(note):
    return ["harp", "bass", "basedrum", "snare", "hat", "guitar", "flute",
            "bell", "chime", "xylophone", "iron_xylophone", "cow_bell",
            "didgeridoo", "bit", "banjo", "pling"][note]


def nbt_string(value):
    encoded = value.encode("utf-8")
    return struct.pack(">H", len(encoded)) + encoded


def tag(kind, name, payload):
    return bytes([kind]) + nbt_string(name) + payload


def comp(fields):
    return b"".join(fields) + b"\x00"


def int_tag(name, value):
    return tag(3, name, struct.pack(">i", int(value)))


def int_value(value):
    return struct.pack(">i", int(value))


def string_tag(name, value):
    return tag(8, name, nbt_string(str(value)))


def list_tag(name, kind, values):
    return tag(9, name, bytes([kind]) + struct.pack(">i", len(values)) +
               b"".join(values))


def structure(notes):
    """notes: list of (tick, key). Return gzipped structure NBT bytes."""
    palette, states = [], {}
    blocks = []
    for tick, key in notes:
        note = max(0, min(24, key - 33))
        instrument = choose_instrument(key)
        state_key = (note, instrument)
        if state_key not in states:
            states[state_key] = len(palette)
            palette.append(comp([
                string_tag("Name", "minecraft:note_block"),
                tag(10, "Properties", comp([
                    string_tag("instrument", instrument),
                    string_tag("note", str(note)),
                    string_tag("powered", "false"),
                ])),
            ]))
        blocks.append(comp([
            list_tag("pos", 3, [int_value(tick), int_value(0), int_value(0)]),
            int_tag("state", states[state_key]),
        ]))
    if not palette:
        palette = [comp([string_tag("Name", "minecraft:air")])]
    last_tick = max((tick for tick, _ in notes), default=0)
    root = comp([
        list_tag("size", 3, [int_value(last_tick + 1), int_value(1), int_value(1)]),
        list_tag("palette", 10, palette),
        list_tag("blocks", 10, blocks),
        int_tag("DataVersion", 3337),
    ])
    return gzip.compress(tag(10, "", root), compresslevel=9, mtime=0)


def transcribe(data, rate, max_seconds):
    values = samples(data)
    limit = min(len(values), int(max_seconds * rate))
    events, last_key, last_tick = [], None, -1
    free = 0
    while free + FRAME <= limit:
        frame = values[free:free + FRAME]
        key = pitch_to_key(detect_pitch(frame, rate))
        tick = int((free / rate) * TPS)
        if key is not None and tick != last_tick:
            # Do not write a solid wall of one-tick notes; a new note is an
            # onset or a pitch change, and very close repeats are merged.
            if last_key is None or key != last_key or tick - last_tick >= max(1, TPS // 8):
                events.append((tick, key))
                last_key = key
            last_tick = tick
        free += HOP
    return events


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__,
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("input", help="MP3, MP4/M4A, WAV or other audio file")
    parser.add_argument("output", help="output .nbt structure")
    parser.add_argument("--max-seconds", type=float, default=60,
                        help="stop after this many seconds (default: 60)")
    args = parser.parse_args(argv)

    if not os.path.isfile(args.input):
        raise SystemExit("no such file: " + args.input)
    data, rate = read_audio(args.input)
    notes = transcribe(data, rate, args.max_seconds)
    if not notes:
        raise SystemExit("no pitched notes were found in the audio")
    payload = structure(notes)
    with open(args.output, "wb") as handle:
        handle.write(payload)
    print("wrote %s: %d notes, %d ticks (%.1f s at %g t/s)" %
          (args.output, len(notes), max(t for t, _ in notes) + 1,
           (max(t for t, _ in notes) + 1) / TPS, TPS))


if __name__ == "__main__":
    main()
