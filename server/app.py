import os
import re
import subprocess
import tempfile
from pathlib import Path

import uvicorn
from fastapi import FastAPI, HTTPException, Query
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import HTMLResponse, Response

api = FastAPI(title="Hydros Speaker YouTube Audio API", version="1.0.0")

api.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_methods=["GET"],
    allow_headers=["*"],
)

VIDEO_ID_RE = re.compile(r"^[a-zA-Z0-9_-]{11}$")
COOKIES_PATH = Path("/tmp/yt_cookies.txt")

try:
    import spaces

    @spaces.GPU
    def _zero_gpu_noop():
        return None
except Exception:
    pass


def _ensure_cookies_file() -> str | None:
    raw = os.environ.get("YT_COOKIES", "").strip()
    if not raw:
        return None
    COOKIES_PATH.write_text(raw, encoding="utf-8")
    return str(COOKIES_PATH)


@api.get("/health")
def health():
    return {"ok": True}


@api.get("/audio")
def download_audio(v: str = Query(..., description="11-char YouTube video ID")):
    video_id = v.strip()
    if not VIDEO_ID_RE.match(video_id):
        raise HTTPException(status_code=400, detail="Invalid YouTube video ID")

    cookies_file = _ensure_cookies_file()
    with tempfile.TemporaryDirectory() as tmpdir:
        raw_tpl = str(Path(tmpdir) / f"{video_id}.%(ext)s")
        aac_path = Path(tmpdir) / f"{video_id}.aac"

        cmd = [
            "yt-dlp",
            "--no-playlist",
            "--no-warnings",
            "-f",
            "bestaudio[ext=m4a]/bestaudio/best",
            "-o",
            raw_tpl,
        ]
        if cookies_file:
            cmd.extend(["--cookies", cookies_file])
        cmd.append(f"https://www.youtube.com/watch?v={video_id}")

        try:
            proc = subprocess.run(
                cmd,
                capture_output=True,
                text=True,
                timeout=90,
            )
        except subprocess.TimeoutExpired:
            raise HTTPException(status_code=504, detail="yt-dlp timed out")

        if proc.returncode != 0:
            err = (proc.stderr or proc.stdout or "yt-dlp failed").strip()
            raise HTTPException(status_code=502, detail=err[-400:])

        downloaded = [p for p in Path(tmpdir).iterdir() if p.is_file()]
        if not downloaded:
            raise HTTPException(status_code=502, detail="No audio file produced")
        src_file = downloaded[0]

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
            ff = subprocess.run(ff_cmd, capture_output=True, text=True, timeout=60)
        except subprocess.TimeoutExpired:
            raise HTTPException(status_code=504, detail="ffmpeg timed out")

        if ff.returncode != 0 or not aac_path.exists():
            err = (ff.stderr or "ffmpeg failed").strip()
            raise HTTPException(status_code=500, detail=err[-400:])

        data = aac_path.read_bytes()
        return Response(
            content=data,
            media_type="audio/aac",
            headers={
                "Content-Disposition": f'attachment; filename="{video_id}.aac"',
                "Cache-Control": "no-store",
            },
        )


@api.get("/", response_class=HTMLResponse)
def root():
    return """<!doctype html>
<html><head><meta charset="utf-8"><title>Hydros Speaker YouTube Audio API</title></head>
<body style="font-family:system-ui,sans-serif;background:#0e1116;color:#f0f2f5;padding:32px">
<h2>Hydros Speaker — YouTube Audio API</h2>
<p>Service is running. Endpoint: <code>GET /audio?v=&lt;YOUTUBE_VIDEO_ID&gt;</code></p>
</body></html>"""


if __name__ == "__main__":
    port = int(os.environ.get("PORT", "7860"))
    uvicorn.run(api, host="0.0.0.0", port=port)
