import os
import re
import subprocess
import tempfile
from pathlib import Path

from fastapi import FastAPI, HTTPException, Query
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import Response

app = FastAPI(title="Hydros Speaker YouTube Audio API (VPS)", version="1.1.0")

app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_methods=["GET"],
    allow_headers=["*"],
)

VIDEO_ID_RE = re.compile(r"^[a-zA-Z0-9_-]{11}$")
COOKIES_ENV_PATH = Path("/tmp/yt_cookies.txt")
COOKIES_FILE_PATH = Path("/app/cookies.txt")


def _resolve_cookies_file() -> str | None:
    if COOKIES_FILE_PATH.is_file() and COOKIES_FILE_PATH.stat().st_size > 0:
        return str(COOKIES_FILE_PATH)
    raw = os.environ.get("YT_COOKIES", "").strip()
    if raw:
        COOKIES_ENV_PATH.write_text(raw, encoding="utf-8")
        return str(COOKIES_ENV_PATH)
    return None


@app.get("/health")
def health():
    return {"ok": True}


@app.get("/audio")
def download_audio(v: str = Query(..., description="11-char YouTube video ID")):
    video_id = v.strip()
    if not VIDEO_ID_RE.match(video_id):
        raise HTTPException(status_code=400, detail="Invalid YouTube video ID")

    cookies_file = _resolve_cookies_file()
    bgutil_url = os.environ.get("BGUTIL_BASE_URL", "").strip()

    with tempfile.TemporaryDirectory() as tmpdir:
        raw_tpl = str(Path(tmpdir) / f"{video_id}.%(ext)s")
        aac_path = Path(tmpdir) / f"{video_id}.aac"

        cmd = [
            "yt-dlp",
            "--no-playlist",
            "--no-warnings",
            "--concurrent-fragments",
            "4",
            "-f",
            "140/bestaudio[ext=m4a]/bestaudio/best",
            "-o",
            raw_tpl,
        ]
        if bgutil_url:
            cmd.extend(
                [
                    "--extractor-args",
                    f"youtubepot-bgutilhttp:base_url={bgutil_url}",
                ]
            )
        if cookies_file:
            cmd.extend(["--cookies", cookies_file])
        cmd.append(f"https://www.youtube.com/watch?v={video_id}")

        try:
            proc = subprocess.run(cmd, capture_output=True, text=True, timeout=90)
        except subprocess.TimeoutExpired:
            raise HTTPException(status_code=504, detail="yt-dlp timed out")

        if proc.returncode != 0:
            err = (proc.stderr or proc.stdout or "yt-dlp failed").strip()
            raise HTTPException(status_code=502, detail=err[-400:])

        downloaded = [p for p in Path(tmpdir).iterdir() if p.is_file()]
        if not downloaded:
            raise HTTPException(status_code=502, detail="No audio file produced")
        src_file = downloaded[0]

        # Fast path: stream-copy AAC directly from M4A/MP4 without CPU re-encoding
        copy_ok = False
        if src_file.suffix.lower() in {".m4a", ".mp4", ".aac"}:
            try:
                ff_copy = subprocess.run(
                    [
                        "ffmpeg",
                        "-y",
                        "-i",
                        str(src_file),
                        "-vn",
                        "-acodec",
                        "copy",
                        "-f",
                        "adts",
                        str(aac_path),
                    ],
                    capture_output=True,
                    text=True,
                    timeout=30,
                )
                copy_ok = ff_copy.returncode == 0 and aac_path.exists()
            except subprocess.TimeoutExpired:
                copy_ok = False

        if not copy_ok:
            ff_cmd = [
                "ffmpeg",
                "-y",
                "-i",
                str(src_file),
                "-vn",
                "-acodec",
                "aac",
                "-b:a",
                "128k",
                "-ar",
                "44100",
                "-ac",
                "2",
                "-f",
                "adts",
                str(aac_path),
            ]
            try:
                ff = subprocess.run(
                    ff_cmd, capture_output=True, text=True, timeout=60
                )
            except subprocess.TimeoutExpired:
                raise HTTPException(status_code=504, detail="ffmpeg timed out")

            if ff.returncode != 0 or not aac_path.exists():
                err = (ff.stderr or "ffmpeg failed").strip()
                raise HTTPException(status_code=500, detail=err[-400:])

        data = aac_path.read_bytes()
        if len(data) < 1024 or data[0] != 0xFF or (data[1] & 0xF6) != 0xF0:
            raise HTTPException(status_code=500, detail="Invalid ADTS AAC output")

        return Response(
            content=data,
            media_type="audio/aac",
            headers={
                "Content-Disposition": f'attachment; filename="{video_id}.aac"',
                "Cache-Control": "no-store",
            },
        )
