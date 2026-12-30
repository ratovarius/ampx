"""Generate the tagged and untagged audio fixtures used by the music library tests.

Encoding uses the system `afconvert` (FLAC, AIFF, M4A), `lameenc` (MP3) and FFmpeg (Opus, Vorbis:
`afconvert` decodes Ogg but cannot write it); tags are written with `mutagen`.
"""

from __future__ import annotations

import io
import json
import math
import shutil
import struct
import subprocess
import tempfile
import wave
from pathlib import Path

import lameenc
from mutagen.aiff import AIFF
from mutagen.flac import FLAC
from mutagen.id3 import APIC, COMM, ID3, RVAD, TALB, TBPM, TCON, TDRC, TIT2, TKEY, TPE1, TPE2, TRCK
from mutagen.mp4 import MP4, MP4Cover, MP4FreeForm
from mutagen.oggopus import OggOpus
from mutagen.oggvorbis import OggVorbis
from mutagen.wave import WAVE
from PIL import Image

SAMPLE_RATE = 44100
CHANNELS = 2
DURATION_SECONDS = 2
FREQUENCY = 440

TAGS = {
    "title": "Library Song",
    "artist": "Library Artist",
    "album": "Library Album",
    "albumArtist": "Album Artist",
    "genre": "Techno",
    "year": 2024,
    "trackNumber": 3,
    "trackTotal": 12,
    "bpm": 130,
    "musicalKey": "Am",
    "comment": "Library fixture",
}


def sine_pcm() -> bytes:
    """Interleaved 16-bit little-endian stereo PCM of a 440 Hz sine at half scale."""
    frames = SAMPLE_RATE * DURATION_SECONDS
    samples = []
    for index in range(frames):
        value = int(16383 * math.sin(2 * math.pi * FREQUENCY * index / SAMPLE_RATE))
        samples.extend((value, value))
    return struct.pack(f"<{len(samples)}h", *samples)


def write_wav(path: Path, pcm: bytes) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    with wave.open(str(path), "wb") as wav_file:
        wav_file.setnchannels(CHANNELS)
        wav_file.setsampwidth(2)
        wav_file.setframerate(SAMPLE_RATE)
        wav_file.writeframes(pcm)


def write_mp3(path: Path, pcm: bytes) -> None:
    encoder = lameenc.Encoder()
    encoder.set_bit_rate(192)
    encoder.set_in_sample_rate(SAMPLE_RATE)
    encoder.set_channels(CHANNELS)
    encoder.set_quality(2)
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(bytes(encoder.encode(pcm) + encoder.flush()))


def afconvert(source: Path, destination: Path, file_format: str, data_format: str) -> None:
    subprocess.run(
        ["afconvert", "-f", file_format, "-d", data_format, str(source), str(destination)],
        check=True,
    )


def id3_frames(*, title: bool = True, artist: bool = True, full: bool = True) -> ID3:
    tags = ID3()
    if title:
        tags.add(TIT2(encoding=3, text=TAGS["title"]))
    if artist:
        tags.add(TPE1(encoding=3, text=TAGS["artist"]))
    if full:
        tags.add(TALB(encoding=3, text=TAGS["album"]))
        tags.add(TPE2(encoding=3, text=TAGS["albumArtist"]))
        tags.add(TCON(encoding=3, text=TAGS["genre"]))
        # Converted to TYER by save_id3/tag_id3_file for ID3v2.3; stays TDRC for ID3v2.4.
        tags.add(TDRC(encoding=3, text=str(TAGS["year"])))
        tags.add(TRCK(encoding=3, text=f"{TAGS['trackNumber']}/{TAGS['trackTotal']}"))
        tags.add(TBPM(encoding=3, text=str(TAGS["bpm"])))
        tags.add(TKEY(encoding=3, text=TAGS["musicalKey"]))
        tags.add(COMM(encoding=3, lang="eng", desc="", text=TAGS["comment"]))
    return tags


def save_id3(tags: ID3, path: Path, version: int) -> None:
    # mutagen keeps v2.4 frames (TDRC) in a v2.3 tag unless converted first; real v2.3 files carry TYER.
    if version == 3:
        tags.update_to_v23()
    tags.save(str(path), v2_version=version)


def tag_id3_file(tagged: WAVE | AIFF, version: int) -> None:
    tagged.add_tags()
    for frame in id3_frames().values():
        tagged.tags.add(frame)
    if version == 3:
        tagged.tags.update_to_v23()
    tagged.save(v2_version=version)


def ffmpeg(source: Path, destination: Path, codec: str) -> None:
    if shutil.which("ffmpeg") is None:
        raise SystemExit("ffmpeg is required for the Ogg fixtures: brew install ffmpeg")
    subprocess.run(
        [
            "ffmpeg",
            "-loglevel",
            "error",
            "-y",
            "-i",
            str(source),
            "-c:a",
            codec,
            "-strict",
            "experimental",
            str(destination),
        ],
        check=True,
    )


def tag_vorbis_comments(audio: FLAC | OggOpus | OggVorbis) -> None:
    audio["TITLE"] = TAGS["title"]
    audio["ARTIST"] = TAGS["artist"]
    audio["ALBUM"] = TAGS["album"]
    audio["ALBUMARTIST"] = TAGS["albumArtist"]
    audio["GENRE"] = TAGS["genre"]
    audio["DATE"] = str(TAGS["year"])
    audio["TRACKNUMBER"] = str(TAGS["trackNumber"])
    audio["TRACKTOTAL"] = str(TAGS["trackTotal"])
    audio["BPM"] = str(TAGS["bpm"])
    audio["INITIALKEY"] = TAGS["musicalKey"]
    audio["COMMENT"] = TAGS["comment"]
    audio.save()


def tag_m4a(path: Path) -> None:
    mp4 = MP4(str(path))
    mp4["\xa9nam"] = [TAGS["title"]]
    mp4["\xa9ART"] = [TAGS["artist"]]
    mp4["\xa9alb"] = [TAGS["album"]]
    mp4["aART"] = [TAGS["albumArtist"]]
    mp4["\xa9gen"] = [TAGS["genre"]]
    mp4["\xa9day"] = [str(TAGS["year"])]
    mp4["trkn"] = [(TAGS["trackNumber"], TAGS["trackTotal"])]
    mp4["tmpo"] = [TAGS["bpm"]]
    mp4["\xa9cmt"] = [TAGS["comment"]]
    mp4["----:com.apple.iTunes:initialkey"] = [MP4FreeForm(TAGS["musicalKey"].encode("utf-8"))]
    mp4.save()


def cover_png() -> bytes:
    """A 1×1 PNG used as embedded artwork."""
    buffer = io.BytesIO()
    Image.new("RGB", (1, 1), (255, 0, 0)).save(buffer, format="PNG")
    return buffer.getvalue()


def id3v22_tag() -> bytes:
    """A hand-built ID3v2.2 tag (mutagen and TagLib write only v2.3/v2.4): title, artist, BPM and key."""
    frames = b""
    for frame_id, text in (
        ("TT2", TAGS["title"]),
        ("TP1", TAGS["artist"]),
        ("TBP", str(TAGS["bpm"])),
        ("TKE", TAGS["musicalKey"]),
    ):
        data = b"\x00" + text.encode("latin-1")
        frames += frame_id.encode("ascii") + len(data).to_bytes(3, "big") + data
    size = len(frames)
    syncsafe = bytes([(size >> 21) & 0x7F, (size >> 14) & 0x7F, (size >> 7) & 0x7F, size & 0x7F])
    return b"ID3\x02\x00\x00" + syncsafe + frames


def write_library_fixtures(fixtures_dir: Path) -> Path:
    """Write every library fixture plus manifest.json under `fixtures_dir / "Library"`."""
    root = fixtures_dir / "Library"
    root.mkdir(parents=True, exist_ok=True)
    pcm = sine_pcm()
    manifest: dict[str, dict[str, object]] = {}

    def record(name: str, container: str, expected: dict[str, object]) -> None:
        manifest[name] = {"container": container, "expected": expected, "size": (root / name).stat().st_size}

    for name, version, container in (
        ("tagged-v23.mp3", 3, "mp3-id3v2.3"),
        ("tagged-v24.mp3", 4, "mp3-id3v2.4"),
    ):
        write_mp3(root / name, pcm)
        save_id3(id3_frames(), root / name, version)
        record(name, container, TAGS)

    for name, title, artist in (("title-only.mp3", True, False), ("artist-only.mp3", False, True)):
        write_mp3(root / name, pcm)
        save_id3(id3_frames(title=title, artist=artist, full=False), root / name, 3)
        expected = {"title": TAGS["title"]} if title else {"artist": TAGS["artist"]}
        record(name, "mp3-id3v2.3", expected)

    for name in ("untagged/Library Artist - Library Song.mp3", "untagged/Library Song.mp3"):
        write_mp3(root / name, pcm)
        record(name, "mp3-untagged", {})

    # Tag writing must keep artwork (DJ mode tag writing).
    write_mp3(root / "artwork-v24.mp3", pcm)
    artwork_tags = id3_frames()
    artwork_tags.add(APIC(encoding=3, mime="image/png", type=3, desc="Cover", data=cover_png()))
    save_id3(artwork_tags, root / "artwork-v24.mp3", 4)
    record("artwork-v24.mp3", "mp3-id3v2.4", TAGS)

    # ID3v2.3 frames TagLib drops when it rewrites a v2.3 tag (RVAD), next to artwork: a write must refuse it.
    write_mp3(root / "rvad-v23.mp3", pcm)
    rvad_tags = id3_frames()
    rvad_tags.add(APIC(encoding=3, mime="image/png", type=3, desc="Cover", data=cover_png()))
    rvad_tags.update_to_v23()
    # Added after the conversion, which would turn it into RVA2 and then drop it.
    rvad_tags.add(RVAD(adjustments=[100, 100]))
    rvad_tags.save(str(root / "rvad-v23.mp3"), v2_version=3)
    record("rvad-v23.mp3", "mp3-id3v2.3", TAGS)

    write_mp3(root / "tagged-v22.mp3", pcm)
    (root / "tagged-v22.mp3").write_bytes(id3v22_tag() + (root / "tagged-v22.mp3").read_bytes())
    record("tagged-v22.mp3", "mp3-id3v2.2", {"title": TAGS["title"], "artist": TAGS["artist"]})

    write_wav(root / "tagged.wav", pcm)
    tag_id3_file(WAVE(str(root / "tagged.wav")), 3)
    record("tagged.wav", "wav-id3v2.3", TAGS)

    with tempfile.TemporaryDirectory() as scratch:
        base = Path(scratch) / "base.wav"
        write_wav(base, pcm)

        afconvert(base, root / "tagged.flac", "flac", "flac")
        tag_vorbis_comments(FLAC(str(root / "tagged.flac")))
        record("tagged.flac", "flac-vorbis", TAGS)

        ffmpeg(base, root / "tagged.opus", "libopus")
        tag_vorbis_comments(OggOpus(str(root / "tagged.opus")))
        record("tagged.opus", "ogg-opus", TAGS)

        ffmpeg(base, root / "tagged.ogg", "vorbis")
        tag_vorbis_comments(OggVorbis(str(root / "tagged.ogg")))
        record("tagged.ogg", "ogg-vorbis", TAGS)

        afconvert(base, root / "tagged.aiff", "AIFF", "BEI16")
        tag_id3_file(AIFF(str(root / "tagged.aiff")), 3)
        record("tagged.aiff", "aiff-id3v2.3", TAGS)

        afconvert(base, root / "tagged.m4a", "m4af", "aac")
        tag_m4a(root / "tagged.m4a")
        record("tagged.m4a", "m4a-itunes", TAGS)

        afconvert(base, root / "artwork.m4a", "m4af", "aac")
        tag_m4a(root / "artwork.m4a")
        mp4 = MP4(str(root / "artwork.m4a"))
        mp4["covr"] = [MP4Cover(cover_png(), imageformat=MP4Cover.FORMAT_PNG)]
        mp4.save()
        record("artwork.m4a", "m4a-itunes", TAGS)

    (root / "manifest.json").write_text(json.dumps(manifest, indent=2, sort_keys=True) + "\n", encoding="utf-8")
    return root
