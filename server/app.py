import os
import re
import subprocess
import tempfile
from pathlib import Path

import gradio as gr
import spaces

VIDEO_ID_RE = re.compile(r"^[a-zA-Z0-9_-]{11}$")
COOKIES_PATH = Path("/tmp/yt_cookies.txt")
OUT_DIR = Path("/tmp/hydros_aac")
OUT_DIR.mkdir(parents=True, exist_ok=True)


@spaces.GPU
def _zero_gpu_noop():
    return "OK"


def download_audio_file(video_id: str) -> tuple[str | None, str]:
    vid = (video_id or "").strip()
    if not VIDEO_ID_RE.match(vid):
        return None, "Invalid YouTube video ID"

    cookies_file = None
    raw_cookies = os.environ.get("YT_COOKIES", "").strip()
    if raw_cookies:
        COOKIES_PATH.write_text(raw_cookies, encoding="utf-8")
        cookies_file = str(COOKIES_PATH)

    aac_path = OUT_DIR / f"{vid}.aac"
    with tempfile.TemporaryDirectory() as tmpdir:
        raw_tpl = str(Path(tmpdir) / f"{vid}.%(ext)s")
        cmd = [
            "yt-dlp",
            "--no-playlist",
            "--no-warnings",
            "--js-runtimes",
            "node",
            "-f",
            "bestaudio[ext=m4a]/bestaudio/best",
            "-o",
            raw_tpl,
        ]
        if cookies_file:
            cmd.extend(["--cookies", cookies_file])
        cmd.append(f"https://www.youtube.com/watch?v={vid}")

        try:
            proc = subprocess.run(cmd, capture_output=True, text=True, timeout=90)
        except subprocess.TimeoutExpired:
            return None, "yt-dlp timed out"

        if proc.returncode != 0:
            err = (proc.stderr or proc.stdout or "yt-dlp failed").strip()
            return None, err[-400:]

        downloaded = [p for p in Path(tmpdir).iterdir() if p.is_file()]
        if not downloaded:
            return None, "No audio file produced"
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
            return None, "ffmpeg timed out"

        if ff.returncode != 0 or not aac_path.exists():
            err = (ff.stderr or "ffmpeg failed").strip()
            return None, err[-400:]

    return str(aac_path), ""


with gr.Blocks(title="Hydros Speaker YouTube Audio API") as demo:
    gr.Markdown("# Hydros Speaker — YouTube Audio API")
    with gr.Row():
        vid_in = gr.Textbox(label="YouTube Video ID", placeholder="dQw4w9WgXcQ")
        dl_btn = gr.Button("Extract AAC")
    file_out = gr.File(label="AAC Output")
    err_out = gr.Textbox(label="Status / Error")
    dl_btn.click(
        download_audio_file,
        inputs=vid_in,
        outputs=[file_out, err_out],
        api_name="download_audio",
    )

    ping_btn = gr.Button("Check ZeroGPU")
    ping_out = gr.Textbox(label="Status")
    ping_btn.click(_zero_gpu_noop, outputs=ping_out, api_name="ping")

if __name__ == "__main__":
    demo.launch()
