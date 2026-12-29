#!/usr/bin/env python3
"""Downloads and packs an offline local caption model bundle (.tar.xz).

Supports both Flutter caption model packs:
  - sense-voice-multi-1.0 (default): Multilingual SenseVoice INT8
    (Chinese / English / Japanese / Korean / Cantonese + built-in punctuation)
    + pyannote Segmentation 3.0 INT8 + 3D-Speaker CAMPPlus (4 files)
  - zipformer-zh-1.0: Streaming Chinese Zipformer Transducer INT8
    + CT-Transformer Punctuation INT8 + pyannote + CAMPPlus (7 files)
"""

from __future__ import annotations

import argparse
import shutil
import sys
import tarfile
import tempfile
import time
import urllib.request
from dataclasses import dataclass
from pathlib import Path

USER_AGENT = "TingReader-ModelBundler/1.1"


@dataclass(frozen=True)
class DirectFile:
    target_name: str
    hf_repo: str
    hf_path: str
    expected_bytes: int


@dataclass(frozen=True)
class ArtifactSpec:
    artifact_id: str
    github_url: str
    is_tar_bz2: bool
    files: tuple[DirectFile, ...]


PYANNOTE_ARTIFACT = ArtifactSpec(
    artifact_id="pyannote-segmentation",
    github_url=(
        "https://github.com/k2-fsa/sherpa-onnx/releases/download/"
        "speaker-segmentation-models/sherpa-onnx-pyannote-segmentation-3-0.tar.bz2"
    ),
    is_tar_bz2=True,
    files=(
        DirectFile(
            target_name="speaker-segmentation.int8.onnx",
            hf_repo="csukuangfj/sherpa-onnx-pyannote-segmentation-3-0",
            hf_path="model.int8.onnx",
            expected_bytes=1_540_506,
        ),
    ),
)

CAMPPLUS_ARTIFACT = ArtifactSpec(
    artifact_id="campplus-embedding",
    github_url=(
        "https://github.com/k2-fsa/sherpa-onnx/releases/download/"
        "speaker-recongition-models/"
        "3dspeaker_speech_campplus_sv_zh-cn_16k-common.onnx"
    ),
    is_tar_bz2=False,
    files=(
        DirectFile(
            target_name="speaker-embedding.onnx",
            hf_repo="csukuangfj/speaker-embedding-models",
            hf_path="3dspeaker_speech_campplus_sv_zh-cn_16k-common.onnx",
            expected_bytes=28_281_139,
        ),
    ),
)

PACKS: dict[str, tuple[ArtifactSpec, ...]] = {
    "sense-voice-multi-1.0": (
        ArtifactSpec(
            artifact_id="sense-voice-asr",
            github_url=(
                "https://github.com/k2-fsa/sherpa-onnx/releases/download/"
                "asr-models/"
                "sherpa-onnx-sense-voice-zh-en-ja-ko-yue-int8-2025-09-09.tar.bz2"
            ),
            is_tar_bz2=True,
            files=(
                DirectFile(
                    target_name="sense-voice.int8.onnx",
                    hf_repo="csukuangfj/sherpa-onnx-sense-voice-zh-en-ja-ko-yue-int8-2025-09-09",
                    hf_path="model.int8.onnx",
                    expected_bytes=237_115_547,
                ),
                DirectFile(
                    target_name="tokens.txt",
                    hf_repo="csukuangfj/sherpa-onnx-sense-voice-zh-en-ja-ko-yue-int8-2025-09-09",
                    hf_path="tokens.txt",
                    expected_bytes=315_894,
                ),
            ),
        ),
        PYANNOTE_ARTIFACT,
        CAMPPLUS_ARTIFACT,
    ),
    "zipformer-zh-1.0": (
        ArtifactSpec(
            artifact_id="zipformer-asr",
            github_url=(
                "https://github.com/k2-fsa/sherpa-onnx/releases/download/"
                "asr-models/"
                "sherpa-onnx-streaming-zipformer-zh-int8-2025-06-30.tar.bz2"
            ),
            is_tar_bz2=True,
            files=(
                DirectFile(
                    target_name="encoder.int8.onnx",
                    hf_repo="csukuangfj/sherpa-onnx-streaming-zipformer-zh-int8-2025-06-30",
                    hf_path="encoder.int8.onnx",
                    expected_bytes=161_141_793,
                ),
                DirectFile(
                    target_name="decoder.onnx",
                    hf_repo="csukuangfj/sherpa-onnx-streaming-zipformer-zh-int8-2025-06-30",
                    hf_path="decoder.onnx",
                    expected_bytes=5_165_083,
                ),
                DirectFile(
                    target_name="joiner.int8.onnx",
                    hf_repo="csukuangfj/sherpa-onnx-streaming-zipformer-zh-int8-2025-06-30",
                    hf_path="joiner.int8.onnx",
                    expected_bytes=1_033_416,
                ),
                DirectFile(
                    target_name="tokens.txt",
                    hf_repo="csukuangfj/sherpa-onnx-streaming-zipformer-zh-int8-2025-06-30",
                    hf_path="tokens.txt",
                    expected_bytes=20_628,
                ),
            ),
        ),
        ArtifactSpec(
            artifact_id="ct-transformer-punct",
            github_url=(
                "https://github.com/k2-fsa/sherpa-onnx/releases/download/"
                "punctuation-models/"
                "sherpa-onnx-punct-ct-transformer-zh-en-vocab272727-2024-04-12-int8.tar.bz2"
            ),
            is_tar_bz2=True,
            files=(
                DirectFile(
                    target_name="punctuation.int8.onnx",
                    hf_repo="ranger810/sherpa-onnx-punct-ct-transformer-zh-en-vocab272727-2024-04-12-int8",
                    hf_path="model.int8.onnx",
                    expected_bytes=75_519_198,
                ),
            ),
        ),
        PYANNOTE_ARTIFACT,
        CAMPPLUS_ARTIFACT,
    ),
}


def _format_mb(size_bytes: int) -> str:
    return f"{size_bytes / 1_000_000:.2f} MB"


def _download_url(url: str, dest: Path, expected_bytes: int = 0) -> int:
    part = dest.with_suffix(dest.suffix + ".part")
    last_error: Exception | None = None
    for attempt in range(1, 4):
        try:
            req = urllib.request.Request(url, headers={"User-Agent": USER_AGENT})
            with urllib.request.urlopen(req, timeout=90) as resp:
                if resp.status not in (200, 206):
                    raise RuntimeError(f"HTTP {resp.status} for {url}")
                received = 0
                with part.open("wb") as out:
                    while True:
                        chunk = resp.read(1024 * 1024)
                        if not chunk:
                            break
                        out.write(chunk)
                        received += len(chunk)
            if received <= 0:
                raise RuntimeError(f"Empty response from {url}")
            if expected_bytes > 0 and received < int(expected_bytes * 0.90):
                raise RuntimeError(
                    f"Unexpected file size from {url}: got {received}, "
                    f"expected ~{expected_bytes}"
                )
            part.replace(dest)
            return received
        except Exception as exc:  # noqa: BLE001
            last_error = exc
            if part.exists():
                part.unlink(missing_ok=True)
            print(
                f"  [attempt {attempt}/3] failed {url}: {exc}",
                file=sys.stderr,
            )
            if attempt < 3:
                time.sleep(attempt * 2)
    raise RuntimeError(f"Download failed for {url}: {last_error}") from last_error


def _extract_from_tar_bz2(
    archive_path: Path,
    artifact_id: str,
    dest_dir: Path,
) -> list[str]:
    extracted: list[str] = []
    with tarfile.open(archive_path, "r:bz2") as tf:
        members = [m for m in tf.getmembers() if m.isfile() and m.size > 0]

        def pick(predicate) -> tarfile.TarInfo | None:
            for member in members:
                base = Path(member.name).name.lower()
                if predicate(base):
                    return member
            return None

        mapping: dict[str, tarfile.TarInfo | None] = {}
        if artifact_id == "sense-voice-asr":
            mapping["sense-voice.int8.onnx"] = pick(
                lambda b: b == "model.int8.onnx"
            ) or pick(lambda b: b.endswith(".int8.onnx"))
            mapping["tokens.txt"] = pick(lambda b: b == "tokens.txt")
        elif artifact_id == "zipformer-asr":
            mapping["encoder.int8.onnx"] = pick(
                lambda b: "encoder" in b and b.endswith(".int8.onnx")
            )
            mapping["decoder.onnx"] = pick(
                lambda b: "decoder" in b
                and b.endswith(".onnx")
                and not b.endswith(".int8.onnx")
            )
            mapping["joiner.int8.onnx"] = pick(
                lambda b: "joiner" in b and b.endswith(".int8.onnx")
            )
            mapping["tokens.txt"] = pick(lambda b: b == "tokens.txt")
        elif artifact_id == "ct-transformer-punct":
            mapping["punctuation.int8.onnx"] = pick(
                lambda b: b == "model.int8.onnx"
            ) or pick(lambda b: b.endswith(".int8.onnx"))
        elif artifact_id == "pyannote-segmentation":
            mapping["speaker-segmentation.int8.onnx"] = pick(
                lambda b: b == "model.int8.onnx"
            ) or pick(lambda b: b.endswith(".int8.onnx"))

        for target_name, member in mapping.items():
            if member is None:
                continue
            src = tf.extractfile(member)
            if src is None:
                continue
            out_path = dest_dir / target_name
            with src, out_path.open("wb") as out:
                shutil.copyfileobj(src, out, length=1024 * 1024)
            extracted.append(target_name)
    return extracted


def _ensure_artifact(
    artifact: ArtifactSpec,
    staging_dir: Path,
    prefer_china_mirror: bool,
) -> None:
    if all(
        (staging_dir / f.target_name).exists()
        and (staging_dir / f.target_name).stat().st_size > 0
        for f in artifact.files
    ):
        print(f"[cache] {artifact.artifact_id} already ready")
        return

    hosts = (
        ("https://hf-mirror.com", "https://huggingface.co")
        if prefer_china_mirror
        else ("https://huggingface.co", "https://hf-mirror.com")
    )

    direct_ok = True
    for file_spec in artifact.files:
        target = staging_dir / file_spec.target_name
        if target.exists() and target.stat().st_size >= int(
            file_spec.expected_bytes * 0.90
        ):
            continue
        fetched = False
        for host in hosts:
            url = f"{host}/{file_spec.hf_repo}/resolve/main/{file_spec.hf_path}"
            print(f"[direct] {file_spec.target_name} <- {url}")
            try:
                size = _download_url(
                    url, target, expected_bytes=file_spec.expected_bytes
                )
                print(f"  ok: {file_spec.target_name} ({_format_mb(size)})")
                fetched = True
                break
            except Exception as exc:  # noqa: BLE001
                print(
                    f"  direct fallback triggered for {file_spec.target_name}: {exc}",
                    file=sys.stderr,
                )
        if not fetched:
            direct_ok = False
            break

    if direct_ok and all(
        (staging_dir / f.target_name).exists()
        and (staging_dir / f.target_name).stat().st_size > 0
        for f in artifact.files
    ):
        return

    archive_urls = (
        [f"https://gh-proxy.org/{artifact.github_url}", artifact.github_url]
        if prefer_china_mirror
        else [artifact.github_url]
    )
    suffix = ".tar.bz2" if artifact.is_tar_bz2 else ".onnx"
    temp_download = staging_dir / f".{artifact.artifact_id}{suffix}"
    downloaded = False
    for url in archive_urls:
        print(f"[github-fallback] {artifact.artifact_id} <- {url}")
        try:
            _download_url(url, temp_download)
            downloaded = True
            break
        except Exception as exc:  # noqa: BLE001
            print(f"  fallback failed: {exc}", file=sys.stderr)
    if not downloaded:
        raise RuntimeError(
            f"All sources failed for artifact {artifact.artifact_id}"
        )

    try:
        if artifact.is_tar_bz2:
            extracted = _extract_from_tar_bz2(
                temp_download, artifact.artifact_id, staging_dir
            )
            print(
                f"  extracted from {temp_download.name}: {', '.join(extracted)}"
            )
        else:
            target = staging_dir / artifact.files[0].target_name
            temp_download.replace(target)
    finally:
        temp_download.unlink(missing_ok=True)


def _pack_tar_xz(
    pack_id: str,
    required_files: tuple[str, ...],
    staging_dir: Path,
    output_path: Path,
    preset: int,
) -> None:
    output_path.parent.mkdir(parents=True, exist_ok=True)
    tmp_out = output_path.with_suffix(output_path.suffix + ".tmp")

    def _normalize_info(ti: tarfile.TarInfo) -> tarfile.TarInfo:
        ti.uid = 0
        ti.gid = 0
        ti.uname = ""
        ti.gname = ""
        ti.mode = 0o644
        return ti

    total_raw = 0
    print(f"[pack] creating {output_path} (pack={pack_id}, xz preset={preset}) ...")
    with tarfile.open(tmp_out, mode="w:xz", preset=preset) as tf:
        for name in required_files:
            src = staging_dir / name
            if not src.exists() or src.stat().st_size <= 0:
                raise RuntimeError(f"Missing required model file: {name}")
            size = src.stat().st_size
            total_raw += size
            arcname = f"{pack_id}/{name}"
            print(f"  + {arcname} ({_format_mb(size)})")
            tf.add(src, arcname=arcname, filter=_normalize_info)

    with tarfile.open(tmp_out, mode="r:xz") as tf:
        archived = {Path(m.name).name: m.size for m in tf.getmembers() if m.isfile()}
    missing = [name for name in required_files if archived.get(name, 0) <= 0]
    if missing:
        tmp_out.unlink(missing_ok=True)
        raise RuntimeError(
            f"Archive verification failed; missing files: {', '.join(missing)}"
        )

    tmp_out.replace(output_path)
    packed_size = output_path.stat().st_size
    ratio = (packed_size / total_raw * 100.0) if total_raw > 0 else 0.0
    print(
        f"[done] {output_path} ready: {_format_mb(packed_size)} "
        f"(from {_format_mb(total_raw)}, {ratio:.1f}%)"
    )


def main() -> int:
    parser = argparse.ArgumentParser(
        description="Download and pack offline caption models (.tar.xz)."
    )
    parser.add_argument(
        "--pack",
        choices=tuple(PACKS.keys()),
        default="sense-voice-multi-1.0",
        help="Model pack to build (default: sense-voice-multi-1.0).",
    )
    parser.add_argument(
        "--output",
        type=Path,
        default=None,
        help="Output .tar.xz path (default: assets/models/<pack>.tar.xz).",
    )
    parser.add_argument(
        "--cache-dir",
        type=Path,
        default=None,
        help="Optional persistent directory to reuse downloaded raw model files.",
    )
    parser.add_argument(
        "--preset",
        type=int,
        default=6,
        choices=range(0, 10),
        help="LZMA compression preset 0-9 (default: 6).",
    )
    parser.add_argument(
        "--prefer-china-mirror",
        action="store_true",
        help="Prefer hf-mirror.com and gh-proxy.org before official endpoints.",
    )
    args = parser.parse_args()

    artifacts = PACKS[args.pack]
    required_files = tuple(
        f.target_name for artifact in artifacts for f in artifact.files
    )
    output_path = args.output or Path(f"assets/models/{args.pack}.tar.xz")

    if args.cache_dir is not None:
        args.cache_dir.mkdir(parents=True, exist_ok=True)
        staging = args.cache_dir
        cleanup = False
    else:
        staging = Path(tempfile.mkdtemp(prefix="ting_caption_models_"))
        cleanup = True

    try:
        for artifact in artifacts:
            _ensure_artifact(
                artifact,
                staging,
                prefer_china_mirror=args.prefer_china_mirror,
            )
        _pack_tar_xz(
            args.pack,
            required_files,
            staging,
            output_path,
            preset=args.preset,
        )
    finally:
        if cleanup:
            shutil.rmtree(staging, ignore_errors=True)

    return 0


if __name__ == "__main__":
    raise SystemExit(main())
